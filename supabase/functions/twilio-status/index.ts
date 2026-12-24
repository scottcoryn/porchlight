import { handleTwilioStatus } from "../_shared/twilio_status_handler.ts";

Deno.serve((req) => handleTwilioStatus(req));
