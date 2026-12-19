import { Box, Text } from "ink";
import type { Profile } from "../artifact/profile.js";
import { bucketTotal } from "../metrics/tokens.js";
import { formatCount, formatDateTime, formatModels, formatMs, formatUsd } from "./format.js";
import { idleNoteText, stalledNoteText } from "./widgets/TimeSplitBar.js";

const LABEL_WIDTH = 10;

function InfoRow({ label, children }: { label: string; children: React.ReactNode }): React.JSX.Element {
  return (
    <Box>
      <Box width={LABEL_WIDTH} flexShrink={0}>
        <Text dimColor>{label}</Text>
      </Box>
      <Box flexDirection="column" flexShrink={1}>
        {children}
      </Box>
    </Box>
  );
}

/**
 * What the two-line header leaves out, one keypress away — the same split the
 * menu bar app makes between its detail header and its ⓘ popover.
 *
 * `timing` is App's long timing note (or null); the Overview's idle note joins
 * it here in full, because the Overview cuts it to one line, and so does what
 * stalled time is, which the Overview only shows as a bar row.
 */
export function InfoView({ profile, timing }: { profile: Profile; timing: string | null }): React.JSX.Element {
  const { session, cost, timeline, modelBreakdown, tokens } = profile;
  const requests = modelBreakdown.coverage.totalRequests;
  const ran = [
    `span ${formatMs(timeline.spanMs)}`,
    `${session.turnCount} turn${session.turnCount === 1 ? "" : "s"}`,
    `${formatCount(requests)} request${requests === 1 ? "" : "s"}`,
  ].join(" · ");
  const usage = [
    `${formatCount(bucketTotal(tokens.totals))} tokens`,
    // Claude Code writes `cost-state` only when the process exits, so a live
    // or killed session has none — say that rather than leave a bare dash.
    cost
      ? formatUsd(cost.totalCostUSD)
      : session.provider && session.provider !== "claude"
        ? "cost unavailable"
        : "cost — (recorded when the session exits)",
    formatModels(session.models),
  ].join(" · ");
  const timingParagraphs = [timing, idleNoteText(profile.phases), stalledNoteText(profile.modelBreakdown.suspectMs)].filter((p): p is string => Boolean(p));

  return (
    <Box flexDirection="column">
      <InfoRow label="Session">
        <Text>{`${session.provider ?? "claude"} · ${session.sessionId}`}</Text>
      </InfoRow>
      <InfoRow label="Project">
        <Text>{session.projectPath ?? "—"}</Text>
      </InfoRow>
      <InfoRow label="Branch">
        <Text>{session.gitBranch ?? "—"}</Text>
      </InfoRow>
      <InfoRow label="Started">
        <Text>{formatDateTime(session.startedAt)}</Text>
      </InfoRow>
      <InfoRow label="Ran">
        <Text>{ran}</Text>
      </InfoRow>
      <InfoRow label="Usage">
        <Text>{usage}</Text>
      </InfoRow>
      {timingParagraphs.length > 0 ? (
        <InfoRow label="Timing">
          {timingParagraphs.map((paragraph, i) => (
            <Box key={i} marginTop={i > 0 ? 1 : 0}>
              <Text>{paragraph}</Text>
            </Box>
          ))}
        </InfoRow>
      ) : null}
      <Box marginTop={1}>
        <Text dimColor>i or Esc close · q quit</Text>
      </Box>
    </Box>
  );
}
