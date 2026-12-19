import { useInput } from "ink";
import { createContext, useContext, useEffect, type MutableRefObject, type ReactNode } from "react";
import { getTabs } from "./shell.js";

interface ScreenInput {
  /** True while something covers the screens (the info view): their keys must not act behind it. */
  suspended: boolean;
  /**
   * How many screens are taking typed text right now (the Tools filter): App's
   * global keys stand down while it is above 0. A count, not a flag, so one
   * input closing never re-arms the keys while another is still open.
   */
  textEntry: MutableRefObject<number>;
}

const ScreenInputContext = createContext<ScreenInput>({ suspended: false, textEntry: { current: 0 } });

/**
 * Ink hands every keypress to every mounted `useInput` handler — there is no
 * focus that swallows a key. This context is how App tells the screens to
 * stand down (info view open) and how a screen tells App the same (typing).
 */
export function ScreenInputProvider({
  suspended,
  textEntry,
  children,
}: {
  suspended: boolean;
  textEntry: MutableRefObject<number>;
  children: ReactNode;
}): React.JSX.Element {
  return <ScreenInputContext.Provider value={{ suspended, textEntry }}>{children}</ScreenInputContext.Provider>;
}

/** The shared input state, for the rare handler that must check it directly (App's Esc). */
export function useScreenInputState(): ScreenInput {
  return useContext(ScreenInputContext);
}

/** `useInput` for screens and tabs: inactive while the info view covers them. */
export function useScreenInput(handler: Parameters<typeof useInput>[0]): void {
  const { suspended } = useContext(ScreenInputContext);
  useInput(handler, { isActive: !suspended });
}

/** Marks this screen as taking typed text while `active`, so App's global keys type instead of act. */
export function useTextEntry(active: boolean): void {
  const { textEntry } = useContext(ScreenInputContext);
  useEffect(() => {
    if (!active) return;
    textEntry.current += 1;
    return () => {
      textEntry.current -= 1;
    };
  }, [active, textEntry]);
}

/** A screen's own keys, followed by the keys that work everywhere. */
export function keyHint(local: string): string {
  const global = `←→/1-${getTabs().length} tabs · i info · q quit`;
  return local ? `${local} · ${global}` : global;
}
