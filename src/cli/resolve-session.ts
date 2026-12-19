import { codexSessionsDir, transcriptId } from "../parse/paths.js";
import { readdir, readFile, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join, relative, sep } from "node:path";
import { parseTranscript } from "../parse/parse-transcript.js";
import type { UserMessage, UserRecord } from "../parse/types.js";
import type { SessionListing } from "../tui/SessionPicker.js";

export type { SessionListing };

export type ResolveSessionResult =
  | { status: "found"; filePath: string; id: string }
  | { status: "ambiguous"; candidates: SessionListing[] }
  | { status: "not-found"; id: string };

export function defaultProjectsDir(): string {
  return join(homedir(), ".claude", "projects");
}

interface CandidateFile {
  id: string;
  filePath: string;
  projectDir: string;
}

async function walk(dir: string, out: string[]): Promise<void> {
  let entries;
  try {
    entries = await readdir(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const entry of entries) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) {
      await walk(full, out);
    } else if (entry.isFile() && !entry.name.startsWith("._") && entry.name.endsWith(".jsonl")) {
      out.push(full);
    }
  }
}

function toCandidate(filePath: string, projectsDir: string): CandidateFile {
  const basename = transcriptId(filePath);
  const rel = relative(projectsDir, filePath);
  const projectDir = rel.split(sep)[0] ?? rel;
  return { id: basename, filePath, projectDir };
}

/**
 * A session id is a uuid, a prefix of one, or an `agent-<hex>` name — all
 * drawn from a narrow alphabet. A chat title (spaces, punctuation, non-Latin
 * text) can never satisfy this, which is what lets `resolveSession` tell the
 * two apart without the caller saying which one they typed.
 */
const SESSION_ID_PATTERN = /^(agent-)?[0-9a-fA-F-]+$/;

export function looksLikeSessionId(input: string): boolean {
  return SESSION_ID_PATTERN.test(input);
}

function extractUserText(content: UserMessage["content"]): string | undefined {
  if (typeof content === "string") {
    return content;
  }
  if (!Array.isArray(content)) {
    return undefined;
  }
  for (const block of content) {
    const text = "text" in block ? block.text : undefined;
    if (block.type === "text" && typeof text === "string" && text.length > 0) {
      return text;
    }
  }
  return undefined;
}

function cleanTitle(title: string | undefined): string | undefined {
  if (title === undefined) {
    return undefined;
  }
  const collapsed = title.replace(/\s+/g, " ").trim();
  return collapsed.length > 0 ? collapsed : undefined;
}

function isGenuineUserPrompt(record: UserRecord): boolean {
  if (record.isMeta) {
    return false;
  }
  const content = record.message?.content;
  if (content === undefined) {
    return false;
  }
  if (typeof content === "string") {
    return content.length > 0;
  }
  return content.length > 0 && content.some((block) => block.type !== "tool_result");
}

async function toListing(candidate: CandidateFile): Promise<SessionListing> {
  const [fileStat, parsed] = await Promise.all([
    stat(candidate.filePath),
    parseTranscript(candidate.filePath),
  ]);

  let cwd: string | undefined;
  let turnCount = 0;
  let customTitle: string | undefined;
  let aiTitle: string | undefined;
  let firstUserText: string | undefined;
  let firstTimestampMs: number | undefined;
  let lastTimestampMs: number | undefined;
  for (const record of parsed.records) {
    if (cwd === undefined && record.cwd !== undefined) {
      cwd = record.cwd;
    }
    if (record.type === "user" && isGenuineUserPrompt(record)) {
      turnCount++;
      if (firstUserText === undefined) {
        firstUserText = extractUserText(record.message?.content);
      }
    }
    if (record.type === "custom-title" && record.customTitle) {
      customTitle = record.customTitle;
    }
    if (record.type === "ai-title" && record.aiTitle) {
      aiTitle = record.aiTitle;
    }
    const recordMs = record.timestamp ? Date.parse(record.timestamp) : NaN;
    if (!Number.isNaN(recordMs)) {
      firstTimestampMs ??= recordMs;
      lastTimestampMs = recordMs;
    }
  }

  const durationMs =
    firstTimestampMs !== undefined && lastTimestampMs !== undefined
      ? lastTimestampMs - firstTimestampMs
      : undefined;

  return {
    id: candidate.id,
    provider: parsed.provider ?? "claude",
    filePath: candidate.filePath,
    projectDir: candidate.projectDir,
    cwd,
    date: fileStat.mtime,
    sizeBytes: fileStat.size,
    turnCount,
    durationMs,
    title: cleanTitle(customTitle ?? aiTitle ?? firstUserText),
  };
}

/** Explicit roots keep tests and custom searches isolated from the user's home. */
export async function resolveSession(
  input: string,
  projectsDir?: string,
  codexDir?: string,
): Promise<ResolveSessionResult> {
  const roots = [projectsDir ?? defaultProjectsDir()];
  if (codexDir || !projectsDir) roots.push(codexDir ?? codexSessionsDir());
  const byId = looksLikeSessionId(input);
  const matches: CandidateFile[] = [];
  for (const root of roots) {
    const files: string[] = [];
    await walk(root, files);
    // Bound concurrent reads even with years of large rollouts.
    for (let i = 0; i < files.length; i += 4) {
      const batch = files.slice(i, i + 4).map((path) => toCandidate(path, root));
      if (byId) matches.push(...batch.filter((file) => file.id.startsWith(input)));
      else {
        const hits = await Promise.all(
          batch.map((file) =>
            readFile(file.filePath, "utf8").then(
              (text) => text.includes(input),
              () => false,
            ),
          ),
        );
        matches.push(...batch.filter((_, index) => hits[index]));
      }
    }
  }
  if (!matches.length) return { status: "not-found", id: input };
  if (matches.length === 1) {
    const { filePath, id } = matches[0]!;
    return { status: "found", filePath, id };
  }
  const candidates: SessionListing[] = [];
  for (const file of matches) candidates.push(await toListing(file));
  candidates.sort((a, b) =>
    byId ? a.projectDir.localeCompare(b.projectDir) : b.date.getTime() - a.date.getTime(),
  );
  return { status: "ambiguous", candidates };
}
