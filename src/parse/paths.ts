import { homedir } from "node:os";
import { basename, join } from "node:path";

export function codexSessionsDir(): string {
  return join(process.env.CODEX_HOME || join(homedir(), ".codex"), "sessions");
}

export function transcriptId(path: string): string {
  const name = basename(path).replace(/\.jsonl?$/i, "");
  return /^rollout-.*-([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$/i.exec(name)?.[1] ?? name;
}
