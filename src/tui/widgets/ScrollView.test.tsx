import { Text } from "ink";
import { render } from "ink-testing-library";
import { describe, expect, it } from "vitest";
import { setTerminalSize } from "../../../test/helpers/terminal.js";
import { ScrollView } from "./ScrollView.js";

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));
const DOWN = "\u001B[B";

function lines(count: number): React.JSX.Element[] {
  return Array.from({ length: count }, (_, i) => <Text key={i}>{`line ${i}`}</Text>);
}

async function renderScroll(height: number, children: React.ReactNode): Promise<ReturnType<typeof render>> {
  const app = render(<ScrollView height={height}>{children}</ScrollView>);
  await tick(); // the effect measures the content and renders again
  return app;
}

describe("ScrollView", () => {
  it("shows everything without markers when it fits", async () => {
    const { lastFrame } = await renderScroll(5, lines(3));
    expect(lastFrame()).toBe("line 0\nline 1\nline 2");
  });

  it("clips and counts the rest", async () => {
    const { lastFrame } = await renderScroll(4, lines(10));
    expect(lastFrame()).toBe("line 0\nline 1\nline 2\nline 3\n↓ 6 more");
  });

  it("down arrow scrolls one line", async () => {
    const app = await renderScroll(4, lines(10));
    app.stdin.write(DOWN);
    await tick();
    expect(app.lastFrame()).toBe("↑ 1 more\nline 1\nline 2\nline 3\nline 4\n↓ 5 more");
  });

  it("stops at the end", async () => {
    const app = await renderScroll(4, lines(10));
    for (let i = 0; i < 20; i++) {
      app.stdin.write(DOWN);
      await tick();
    }
    expect(app.lastFrame()).toBe("↑ 6 more\nline 6\nline 7\nline 8\nline 9");
  });

  it("counts wrapped lines", async () => {
    // 250 characters wrap to three rows at the test renderer's 100 columns.
    const { lastFrame } = await renderScroll(2, [<Text key="long">{"x".repeat(250)}</Text>, <Text key="end">end</Text>]);
    expect(lastFrame()).toContain("↓ 2 more");
  });

  it("recounts after the terminal gets narrower", async () => {
    // 200 characters: two rows at 100 columns, five at 40.
    const app = await renderScroll(2, <Text>{"word ".repeat(40).trim()}</Text>);
    expect(app.lastFrame()).not.toContain("more");

    setTerminalSize(app.stdout, { columns: 40 });
    await tick();
    await tick();
    expect(app.lastFrame()).toContain("↓ 3 more");
  });
});

