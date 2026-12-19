import { Text } from "ink";
import { render } from "ink-testing-library";
import { createElement } from "react";
import { describe, expect, it } from "vitest";
import { setTerminalSize } from "../../test/helpers/terminal.js";
import { useListRows, useTerminalRows, windowStart } from "./layout.js";

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));

function RowsProbe(): React.JSX.Element {
  return createElement(Text, null, String(useTerminalRows()));
}

function ListProbe({ reserved }: { reserved: number }): React.JSX.Element {
  return createElement(Text, null, String(useListRows(reserved)));
}

describe("useTerminalRows", () => {
  it("useTerminalRows defaults to 24", () => {
    const { lastFrame } = render(createElement(RowsProbe));
    expect(lastFrame()).toBe("24");
  });

  it("useTerminalRows follows resize", async () => {
    const app = render(createElement(RowsProbe));
    setTerminalSize(app.stdout, { rows: 40 });
    await tick();
    expect(app.lastFrame()).toBe("40");
  });
});

describe("useListRows", () => {
  it("useListRows subtracts frame and reserved rows", async () => {
    const app = render(createElement(ListProbe, { reserved: 3 }));
    setTerminalSize(app.stdout, { rows: 24 });
    await tick();
    expect(app.lastFrame()).toBe("15");
  });

  it("useListRows never drops below 5", async () => {
    const app = render(createElement(ListProbe, { reserved: 3 }));
    setTerminalSize(app.stdout, { rows: 10 });
    await tick();
    expect(app.lastFrame()).toBe("5");
  });
});

describe("windowStart", () => {
  it.each([
    [0, 3, 5, 0],
    [10, 20, 5, 8],
    [19, 20, 5, 15],
    [4, 4, 5, 0],
  ])("windowStart(%i, %i, %i) is %i", (selected, total, visible, want) => {
    expect(windowStart(selected, total, visible)).toBe(want);
  });
});
