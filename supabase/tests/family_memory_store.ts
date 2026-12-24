import type { FamilyRpcClient } from "../functions/_shared/family_handlers.ts";

export type FailPoint =
  | "families"
  | "family_members"
  | "home_locations"
  | "caregivers"
  | "teens"
  | "profiles";

type Profile = { id: string; display_name: string; phone_e164: string | null };
type Family = Record<string, unknown> & { id: string; invite_code: string };
type Member = { family_id: string; user_id: string; role: "parent" | "teen"; parent_slot: number | null };
type Home = { family_id: string; label: string };
type Caregiver = { family_id: string; user_id: string; phone_e164: string | null };
type Teen = { user_id: string; family_id: string };

type Snapshot = {
  families: Family[];
  members: Member[];
  homes: Home[];
  caregivers: Caregiver[];
  teens: Teen[];
  profiles: Profile[];
};

export class FamilyMemoryStore implements FamilyRpcClient {
  families: Family[] = [];
  members: Member[] = [];
  homes: Home[] = [];
  caregivers: Caregiver[] = [];
  teens: Teen[] = [];
  profiles: Profile[] = [];
  failAt: FailPoint | null = null;
  rpcError: string | null = null;
  private locks = new Map<string, Promise<void>>();
  private inviteSeq = 0;

  seedProfile(id: string, phone: string | null = null, displayName = "") {
    this.profiles.push({ id, display_name: displayName, phone_e164: phone });
  }

  seedFamily(invite: string, parents: string[] = []) {
    const id = crypto.randomUUID();
    this.families.push({ id, invite_code: invite, name: "Our family" });
    parents.forEach((userId, index) => {
      this.members.push({ family_id: id, user_id: userId, role: "parent", parent_slot: index + 1 });
    });
    return id;
  }

  snapshot(): Snapshot {
    return structuredClone({
      families: this.families,
      members: this.members,
      homes: this.homes,
      caregivers: this.caregivers,
      teens: this.teens,
      profiles: this.profiles,
    });
  }

  restore(snapshot: Snapshot) {
    this.families = snapshot.families;
    this.members = snapshot.members;
    this.homes = snapshot.homes;
    this.caregivers = snapshot.caregivers;
    this.teens = snapshot.teens;
    this.profiles = snapshot.profiles;
  }

  async rpc(fn: string, args: Record<string, unknown>) {
    if (this.rpcError) return { data: null, error: { message: this.rpcError } };
    return await this.withLock("store", async () => {
      const before = this.snapshot();
      try {
        const data = fn === "create_family_atomic"
          ? this.createFamily(args)
          : fn === "join_family_atomic"
          ? await this.joinFamily(args)
          : null;
        if (!data) return { data: null, error: { message: `Unknown rpc ${fn}` } };
        return { data, error: null };
      } catch (error) {
        this.restore(before);
        return { data: null, error: { message: error instanceof Error ? error.message : String(error) } };
      }
    });
  }

  private async withLock<T>(key: string, work: () => Promise<T> | T): Promise<T> {
    const previous = this.locks.get(key) ?? Promise.resolve();
    let release: () => void = () => {};
    const current = new Promise<void>((resolve) => {
      release = resolve;
    });
    this.locks.set(key, previous.then(() => current));
    await previous;
    try {
      return await work();
    } finally {
      release();
    }
  }

  private fail(point: FailPoint) {
    if (this.failAt === point) throw new Error(`injected failure at ${point}`);
  }

  private profile(userId: string): Profile {
    const profile = this.profiles.find((row) => row.id === userId);
    if (!profile) throw new Error("Profile not found");
    return profile;
  }

  private createFamily(args: Record<string, unknown>) {
    const userId = String(args.p_user_id);
    if (this.members.some((row) => row.user_id === userId)) {
      return { status: "already_in_family" };
    }
    const profile = this.profile(userId);
    this.fail("families");
    this.inviteSeq += 1;
    const family: Family = {
      id: crypto.randomUUID(),
      name: String(args.p_name ?? "Our family"),
      invite_code: `INV${String(this.inviteSeq).padStart(3, "0")}`,
      home_address: args.p_home_address ?? null,
      home_lat: args.p_home_lat ?? null,
      home_lng: args.p_home_lng ?? null,
    };
    this.families.push(family);
    this.fail("family_members");
    this.members.push({ family_id: family.id, user_id: userId, role: "parent", parent_slot: 1 });
    if (family.home_lat != null && family.home_lng != null) {
      this.fail("home_locations");
      this.homes.push({ family_id: family.id, label: "Primary Home" });
    }
    this.fail("caregivers");
    const submitted = typeof args.p_phone_e164 === "string" && args.p_phone_e164.trim()
      ? args.p_phone_e164.trim()
      : null;
    const caregiverPhone = submitted ?? profile.phone_e164;
    this.caregivers.push({ family_id: family.id, user_id: userId, phone_e164: caregiverPhone });
    this.fail("profiles");
    profile.display_name = String(args.p_display_name ?? "Parent");
    if (submitted) profile.phone_e164 = submitted;
    return { status: "created", family };
  }

  private async joinFamily(args: Record<string, unknown>) {
    const userId = String(args.p_user_id);
    const code = String(args.p_invite_code ?? "").trim().toUpperCase();
    const family = this.families.find((row) => row.invite_code === code);
    if (!family) return { status: "not_found" };

    return await Promise.resolve().then(() => {
      const profile = this.profile(userId);
      const existing = this.members.find((row) => row.user_id === userId);
      if (existing && existing.family_id !== family.id) {
        return { status: "already_in_other_family" };
      }
      const submitted = typeof args.p_phone_e164 === "string" && args.p_phone_e164.trim()
        ? args.p_phone_e164.trim()
        : null;
      const displayName = typeof args.p_display_name === "string" && args.p_display_name.trim()
        ? args.p_display_name.trim()
        : null;

      if (existing && existing.family_id === family.id) {
        if (existing.role === "teen" && !this.teens.some((row) => row.user_id === userId)) {
          this.fail("teens");
          this.teens.push({ user_id: userId, family_id: family.id });
        }
        this.fail("profiles");
        if (displayName) profile.display_name = displayName;
        if (submitted) profile.phone_e164 = submitted;
        return {
          status: "already_member",
          already_member: true,
          family,
          role: existing.role,
          parent_slot: existing.parent_slot,
        };
      }

      const role = args.p_role === "teen" ? "teen" : "parent";
      let parentSlot: number | null = null;
      if (role === "parent") {
        const taken = new Set(
          this.members.filter((row) => row.family_id === family.id && row.role === "parent").map((row) => row.parent_slot),
        );
        if (!taken.has(1)) parentSlot = 1;
        else if (!taken.has(2)) parentSlot = 2;
        else return { status: "parents_full" };
      }

      this.fail("family_members");
      this.members.push({ family_id: family.id, user_id: userId, role, parent_slot: parentSlot });
      if (role === "teen") {
        this.fail("teens");
        this.teens = this.teens.filter((row) => row.user_id !== userId);
        this.teens.push({ user_id: userId, family_id: family.id });
      }
      this.fail("profiles");
      if (displayName) profile.display_name = displayName;
      if (submitted) profile.phone_e164 = submitted;
      return { status: "joined", family, role, parent_slot: parentSlot };
    });
  }
}
