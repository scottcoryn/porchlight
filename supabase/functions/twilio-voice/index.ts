import { handleTwilioVoice } from "../_shared/twilio_voice_handler.ts";

Deno.serve((req) => handleTwilioVoice(req));
