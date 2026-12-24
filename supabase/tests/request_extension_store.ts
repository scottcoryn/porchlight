import type {
  ExtensionRequestRow,
  NightRow,
  QueryError,
  RequestExtensionDeps,
  TeenExtensionRow,
} from "../functions/_shared/request_extension.ts";

type NightRecord = NightRow & {
  teen_id: string;
  family_id: string;
  night_date: string;
  effective_curfew_at: string;
};

export class RequestExtensionMemoryStore {
  now = new Date("2026-12-24T16:29:00.000Z");
  teen: TeenExtensionRow | null = {
    user_id: "teen-1",
    family_id: "family-1",
    weeknight_curfew: "22:00:00",
    weekend_curfew: "23:30:00",
  };
  family: { timezone: string | null } | null = { timezone: "America/Indianapolis" };
  override: { curfew_time: string | null } | null = null;
  nights: NightRecord[] = [];
  requests: ExtensionRequestRow[] = [];
  displayName: string | null = "Johnny";
  parents = ["parent-1"];
  pushes: { userIds: string[]; teenName: string; requestId: string }[] = [];
  fail: Partial<Record<
    | "teen"
    | "family"
    | "override"
    | "nightRead"
    | "nightInsert"
    | "pending"
    | "insertRequest"
    | "profile"
    | "parents",
    string
  >> = {};
  nightInsertCount = 0;
  requestInsertCount = 0;

  deps(): RequestExtensionDeps {
    return {
      now: () => this.now,
      getTeen: async () => this.result("teen", this.teen),
      getFamily: async () => this.result("family", this.family),
      getOverride: async () => this.result("override", this.override),
      getNight: async (teenId, nightDate) =>
        this.result(
          "nightRead",
          this.nights.find((night) => night.teen_id === teenId && night.night_date === nightDate) ?? null,
        ),
      insertNight: async (row) => {
        this.nightInsertCount += 1;
        if (this.fail.nightInsert) return { data: null, error: { message: this.fail.nightInsert } };
        const night = { id: `night-${this.nights.length + 1}`, ...row };
        this.nights.push(night);
        return { data: { id: night.id }, error: null };
      },
      getPendingExtension: async (teenId, nightId) =>
        this.result(
          "pending",
          this.requests.find((request) =>
            request.teen_id === teenId && request.night_id === nightId && request.status === "pending"
          ) ?? null,
        ),
      insertExtension: async (row) => {
        this.requestInsertCount += 1;
        if (this.fail.insertRequest) return { data: null, error: { message: this.fail.insertRequest } };
        const request = {
          id: `request-${this.requests.length + 1}`,
          status: "pending",
          ...row,
        };
        this.requests.push(request);
        return { data: request, error: null };
      },
      getDisplayName: async () => this.result("profile", this.displayName),
      parentUserIds: async () => this.result("parents", this.parents),
      pushParents: async (userIds, teenName, requestId) => {
        this.pushes.push({ userIds, teenName, requestId });
      },
    };
  }

  private result<T>(key: keyof RequestExtensionMemoryStore["fail"], data: T): {
    data: T;
    error: QueryError | null;
  } {
    const message = this.fail[key];
    if (message) return { data: null as T, error: { message } };
    return { data, error: null };
  }
}
