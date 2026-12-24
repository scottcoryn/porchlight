type Profile = { id: string; display_name: string; phone_e164: string | null };
type Member = { family_id: string; user_id: string; role: "parent" | "teen" };
type Caregiver = {
  id: string;
  family_id: string;
  user_id: string | null;
  display_name: string;
  role: string;
  phone_e164: string | null;
  alert_enabled: boolean;
};

/** In-memory stand-in for public.set_own_wakeup_phone. One call is one transaction. */
export class WakeUpPhoneRpcStore {
  uid: string | null = "parent-1";
  profiles: Profile[] = [
    { id: "parent-1", display_name: "Scott", phone_e164: "+15555550101" },
    { id: "parent-2", display_name: "Stephanie", phone_e164: "+15555550102" },
    { id: "teen-1", display_name: "Johnny", phone_e164: null },
  ];
  members: Member[] = [
    { family_id: "family-1", user_id: "parent-1", role: "parent" },
    { family_id: "family-1", user_id: "parent-2", role: "parent" },
    { family_id: "family-1", user_id: "teen-1", role: "teen" },
  ];
  caregivers: Caregiver[] = [
    {
      id: "cg-1",
      family_id: "family-1",
      user_id: "parent-1",
      display_name: "Scott",
      role: "Parent",
      phone_e164: "+15555550101",
      alert_enabled: true,
    },
    {
      id: "cg-2",
      family_id: "family-1",
      user_id: "parent-2",
      display_name: "Stephanie",
      role: "Parent",
      phone_e164: "+15555550102",
      alert_enabled: true,
    },
    {
      id: "cg-3",
      family_id: "family-1",
      user_id: null,
      display_name: "Kara",
      role: "Caregiver",
      phone_e164: "+15555550103",
      alert_enabled: true,
    },
  ];
  failCaregiverWrite = false;

  setOwnWakeUpPhone(phone: string | null): { phone_e164: string } {
    const snapshot = structuredClone({
      profiles: this.profiles,
      caregivers: this.caregivers,
    });
    try {
      return this.apply(phone);
    } catch (error) {
      this.profiles = snapshot.profiles;
      this.caregivers = snapshot.caregivers;
      throw error;
    }
  }

  private apply(raw: string | null): { phone_e164: string } {
    const uid = this.uid;
    if (!uid) throw new Error("Not authenticated");

    const phone = (raw ?? "").trim();
    if (!/^\+[1-9][0-9]{7,14}$/.test(phone)) {
      throw new Error("Enter a valid phone number in E.164 format");
    }

    const membership = this.members.find((row) => row.user_id === uid && row.role === "parent");
    if (!membership) throw new Error("Only a parent can save a wake-up phone");

    const profile = this.profiles.find((row) => row.id === uid);
    if (!profile) throw new Error("Profile not found");
    profile.phone_e164 = phone;

    if (this.failCaregiverWrite) {
      throw new Error("caregiver write failed");
    }

    const ownRows = this.caregivers.filter((row) =>
      row.family_id === membership.family_id && row.user_id === uid
    );
    if (ownRows.length === 0) {
      this.caregivers.push({
        id: `cg-${this.caregivers.length + 1}`,
        family_id: membership.family_id,
        user_id: uid,
        display_name: profile.display_name.trim() || "Parent",
        role: "Parent",
        phone_e164: phone,
        alert_enabled: true,
      });
    } else {
      for (const row of ownRows) row.phone_e164 = phone;
    }

    return { phone_e164: phone };
  }
}
