import { placeVoiceCall } from "./twilio.ts";
import type { VoiceCallRuntime } from "./voice_call_runtime.ts";

export async function dispatchClaimedRetry(input: {
  runtime: VoiceCallRuntime;
  placeCall?: typeof placeVoiceCall;
  nightId: string;
  parentSlot: 1 | 2;
  nextAttempt: number;
  dispatchToken: string | null;
  originalCalledTo?: string | null;
}): Promise<"placed" | "failed" | "skipped" | "acknowledged" | "recipient_changed" | "sequence_closed"> {
  let phone: string | null;
  try {
    phone = await input.runtime.resolvePhone(input.nightId, input.parentSlot);
  } catch (error) {
    console.error("voicemail retry destination lookup failed", error);
    return "skipped";
  }
  if (!phone) {
    await input.runtime.failDispatch(
      input.nightId,
      input.parentSlot,
      input.nextAttempt,
      input.dispatchToken,
    );
    return "failed";
  }

  try {
    const matches = await input.runtime.recipientMatches(input.nightId, input.parentSlot, phone);
    if (!matches) {
      await input.runtime.failDispatch(
        input.nightId,
        input.parentSlot,
        input.nextAttempt,
        input.dispatchToken,
      );
      return "recipient_changed";
    }
  } catch (error) {
    console.error("voicemail retry recipient check failed", error);
    return "skipped";
  }

  if (input.originalCalledTo && input.originalCalledTo.trim() !== phone.trim()) {
    await input.runtime.failDispatch(
      input.nightId,
      input.parentSlot,
      input.nextAttempt,
      input.dispatchToken,
    );
    return "recipient_changed";
  }

  try {
    if (await input.runtime.sequenceClosed(input.nightId, input.parentSlot)) {
      await input.runtime.failDispatch(
        input.nightId,
        input.parentSlot,
        input.nextAttempt,
        input.dispatchToken,
      );
      return "sequence_closed";
    }
  } catch (error) {
    console.error("voicemail retry sequence check failed", error);
    return "skipped";
  }

  // Recheck both acknowledgement stores after the async route and recipient lookups.
  try {
    if (await input.runtime.isAcknowledged(input.nightId)) {
      await input.runtime.failDispatch(
        input.nightId,
        input.parentSlot,
        input.nextAttempt,
        input.dispatchToken,
      );
      return "acknowledged";
    }
  } catch (error) {
    console.error("voicemail retry acknowledgement recheck failed", error);
    return "skipped";
  }

  let sid: string | null = null;
  try {
    sid = input.placeCall
      ? await input.placeCall({
        to: phone,
        nightId: input.nightId,
        parentSlot: input.parentSlot,
        attempt: input.nextAttempt,
        machineDetection: true,
      })
      : await input.runtime.placeRetry({
        to: phone,
        nightId: input.nightId,
        parentSlot: input.parentSlot,
        attempt: input.nextAttempt,
      });
  } catch (error) {
    console.error("voicemail retry failed", error);
    await input.runtime.failDispatch(
      input.nightId,
      input.parentSlot,
      input.nextAttempt,
      input.dispatchToken,
    );
    return "failed";
  }
  if (!sid) {
    await input.runtime.failDispatch(
      input.nightId,
      input.parentSlot,
      input.nextAttempt,
      input.dispatchToken,
    );
    return "failed";
  }
  try {
    await input.runtime.bindSid({
      nightId: input.nightId,
      parentSlot: input.parentSlot,
      attempt: input.nextAttempt,
      callSid: sid,
    });
  } catch (error) {
    console.error("voicemail retry CallSid bind failed", error);
    return "skipped";
  }
  return "placed";
}
