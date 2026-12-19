import { createReadStream } from "node:fs";
import { createInterface } from "node:readline";
import { KNOWN_RECORD_TYPES, type ParseResult, type TranscriptRecord } from "./types.js";

import { appendCodex, CodexStream, importJson, message, object } from "./imports.js";

const KNOWN_TYPE_SET = new Set<string>(KNOWN_RECORD_TYPES);

/**
 * Streams a transcript file line by line, never loading it whole.
 * A malformed line or an unknown record type never aborts the run; both are
 * counted in `diagnostics` instead. Only a stream-level failure (e.g. the
 * file does not exist or is unreadable) rejects.
 */
export async function parseTranscript(filePath: string, conversation?: string): Promise<ParseResult> {
  if (/\.json$/i.test(filePath)) return importJson(filePath, conversation);
  if (conversation) throw new Error("--conversation requires a JSON export");
  let provider: ParseResult["provider"] = "claude";
  const codex = new CodexStream();
  // Some clients persist only user_message/agent_message events. Prefer
  // response items whenever present, since they also contain tool calls.
  const eventStream = new CodexStream();
  let hasResponseMessages = false;
  const fallback: TranscriptRecord[] = [];
  const records: TranscriptRecord[] = [];
  const diagnostics: ParseResult["diagnostics"] = {
    skippedLines: 0,
    unknownRecordTypes: {},
  };

  const lines = createInterface({
    input: createReadStream(filePath, { encoding: "utf8" }),
    crlfDelay: Infinity,
  });

  for await (const line of lines) {
    if (line.trim().length === 0) {
      continue;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(line);
    } catch {
      diagnostics.skippedLines++;
      continue;
    }

    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
      diagnostics.skippedLines++;
      continue;
    }

    const row = object(parsed);
    const type = row.type;
    if (
      provider === "codex" ||
      (["session_meta", "turn_context", "response_item", "event_msg", "token_usage_record"].includes(
        String(type),
      ) &&
        row.payload)
    ) {
      provider = "codex";
      const payload = object(row.payload);
      const decoded = codex.feed(row);
      if (type === "response_item" && payload.type === "message" && decoded.length) {
        hasResponseMessages = true;
        fallback.length = 0;
      }
      if (!hasResponseMessages) {
        if (type === "event_msg" && (payload.type === "user_message" || payload.type === "agent_message")) {
          appendCodex(
            fallback,
            eventStream.feed({
              ...row,
              type: "response_item",
              payload: {
                type: "message",
                role: payload.type === "user_message" ? "user" : "assistant",
                content: payload.message,
              },
            }),
          );
        } else appendCodex(fallback, eventStream.feed(row));
      }
      appendCodex(records, decoded);
      continue;
    }
    if (typeof row.role === "string" && !row.message) {
      provider = "generic";
      const record = message(row);
      if (record) records.push(record);
      continue;
    }
    if (typeof type !== "string") {
      diagnostics.skippedLines++;
      continue;
    }

    if (!KNOWN_TYPE_SET.has(type)) {
      diagnostics.unknownRecordTypes[type] = (diagnostics.unknownRecordTypes[type] ?? 0) + 1;
      continue;
    }

    records.push(parsed as TranscriptRecord);
  }

  if (!hasResponseMessages && fallback.some((r) => r.type === "user")) {
    return { provider, records: fallback, diagnostics };
  }
  return { provider, records, diagnostics };
}
