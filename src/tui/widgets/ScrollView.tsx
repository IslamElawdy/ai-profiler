import { Box, Text, measureElement, type DOMElement } from "ink";
import { useEffect, useRef, useState } from "react";
import { useScreenInput } from "../keys.js";
import { useTerminalColumns } from "../layout.js";

/**
 * Shows `height` rows of its children and scrolls the rest with ↑↓, for the
 * screens that are a long page rather than a list (Hooks, Context).
 *
 * The content is laid out whole inside a box of fixed height that clips it,
 * and shifted up by a negative margin. Its rendered height is measured after
 * each render, so a line that wraps counts as the rows it really takes — no
 * screen has to flatten itself into single-row lines to be scrollable.
 */
export function ScrollView({ height, children }: { height: number; children: React.ReactNode }): React.JSX.Element {
  const content = useRef<DOMElement>(null);
  const [total, setTotal] = useState(0);
  const [offset, setOffset] = useState(0);
  // Not read: subscribing re-renders on a width change, so the effect below
  // measures the rows the content takes at the new width.
  useTerminalColumns();

  useEffect(() => {
    if (!content.current) return;
    const measured = measureElement(content.current).height;
    if (measured !== total) setTotal(measured);
  });

  const maxOffset = Math.max(0, total - height);
  const shown = Math.min(offset, maxOffset);
  const below = Math.max(0, total - shown - height);

  useScreenInput((_input, key) => {
    if (key.upArrow) setOffset(Math.max(0, shown - 1));
    else if (key.downArrow) setOffset(Math.min(maxOffset, shown + 1));
  });

  return (
    <Box flexDirection="column">
      {shown > 0 ? <Text dimColor>↑ {shown} more</Text> : null}
      <Box height={total > 0 ? Math.min(height, total) : height} overflowY="hidden" flexDirection="column">
        <Box ref={content} marginTop={-shown} flexDirection="column" flexShrink={0}>
          {children}
        </Box>
      </Box>
      {below > 0 ? <Text dimColor>↓ {below} more</Text> : null}
    </Box>
  );
}
