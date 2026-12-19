import { Text } from "ink";
import { render } from "ink-testing-library";
import { createElement, useRef, useState, type MutableRefObject } from "react";
import { beforeEach, describe, expect, it } from "vitest";
import { ScreenInputProvider, keyHint, useScreenInput, useTextEntry } from "./keys.js";
import { __resetTabsForTest, registerTab } from "./shell.js";

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));

describe("keyHint", () => {
  beforeEach(() => {
    __resetTabsForTest();
    for (let i = 0; i < 7; i++) {
      registerTab({ id: `t${i}`, title: `T${i}`, render: () => createElement(Text, null, "x") });
    }
  });

  it("keyHint appends the global keys", () => {
    expect(keyHint("↑↓ select")).toBe("↑↓ select · ←→/1-7 tabs · i info · q quit");
    expect(keyHint("")).toBe("←→/1-7 tabs · i info · q quit");
  });
});

function Counter(): React.JSX.Element {
  const [count, setCount] = useState(0);
  useScreenInput(() => setCount((c) => c + 1));
  return createElement(Text, null, `count=${count}`);
}

function Host({ suspended }: { suspended: boolean }): React.JSX.Element {
  const textEntry = useRef(0);
  return createElement(ScreenInputProvider, { suspended, textEntry }, createElement(Counter));
}

describe("useScreenInput", () => {
  it("useScreenInput is silent while suspended", async () => {
    const app = render(createElement(Host, { suspended: true }));
    await tick();
    app.stdin.write("x");
    await tick();
    expect(app.lastFrame()).toBe("count=0");

    app.rerender(createElement(Host, { suspended: false }));
    await tick();
    app.stdin.write("x");
    await tick();
    expect(app.lastFrame()).toBe("count=1");
  });
});

function Typing({ active = true }: { active?: boolean }): React.JSX.Element {
  useTextEntry(active);
  return createElement(Text, null, "typing");
}

describe("useTextEntry", () => {
  it("useTextEntry raises the shared flag", async () => {
    const textEntry: MutableRefObject<number> = { current: 0 };
    const app = render(
      createElement(ScreenInputProvider, { suspended: false, textEntry }, createElement(Typing)),
    );
    await tick();
    expect(textEntry.current).toBe(1);

    app.unmount();
    expect(textEntry.current).toBe(0);
  });

  it("two text entries: ending one keeps global keys down", async () => {
    const textEntry: MutableRefObject<number> = { current: 0 };
    const both = (firstActive: boolean) =>
      createElement(
        ScreenInputProvider,
        { suspended: false, textEntry },
        createElement(Typing, { key: "a", active: firstActive }),
        createElement(Typing, { key: "b" }),
      );
    const app = render(both(true));
    await tick();
    expect(textEntry.current).toBe(2);

    app.rerender(both(false));
    await tick();
    expect(textEntry.current).toBe(1); // the other one is still typing

    app.unmount();
    expect(textEntry.current).toBe(0);
  });
});
