// Bundled script widgets show their fixed text in the app's language
// (`ctx.locale`): Korean for `ko`, otherwise the English exactly as before.
// What they run, store and send back as actions is the same in both.
import {
  context,
  fireTimer,
  host,
  JsonRpcError,
  ProtocolErrorCode,
  sendAction,
  strings,
} from "barshelf";
import focusTimer from "../../widgets/focus-timer/index.ts";
import battery from "../../examples/battery/index.ts";
import clipboardShelf from "../../widgets/clipboard-shelf/index.ts";

function assert(
  condition: unknown,
  message = "assertion failed",
): asserts condition {
  if (!condition) throw new Error(message);
}

function assertEquals(actual: unknown, expected: unknown, message = ""): void {
  assert(
    JSON.stringify(actual) === JSON.stringify(expected),
    `${message} expected ${JSON.stringify(expected)}, got ${
      JSON.stringify(actual)
    }`,
  );
}

function shows(text: string): void {
  const shown = strings(host.lastRender);
  assert(shown.includes(text), `"${text}" not in ${JSON.stringify(shown)}`);
}

function hides(text: string): void {
  const shown = strings(host.lastRender);
  assert(
    !shown.includes(text),
    `"${text}" should not be in ${JSON.stringify(shown)}`,
  );
}

/** Event ids and icons a render sends back: never translated. */
function actionIds(): string[] {
  const ids: string[] = [];
  const walk = (value: unknown) => {
    if (Array.isArray(value)) return value.forEach(walk);
    if (value === null || typeof value !== "object") return;
    const record = value as Record<string, unknown>;
    const action = record.action as Record<string, unknown> | undefined;
    if (action?.type === "event") {
      ids.push(String(action.id ?? action.actionId ?? action.name));
    }
    Object.values(record).forEach(walk);
  };
  walk(host.lastRender.root);
  return ids;
}

const NOW = Date.UTC(2026, 9, 24, 1, 0, 0);

function load(locale: string, settings: Record<string, unknown> = {}) {
  return context({
    widgetId: "test",
    reason: "open" as const,
    now: NOW,
    locale,
    appearance: "light" as const,
    settings,
  });
}

// MARK: Focus Timer

Deno.test("Focus Timer reads in Korean through a session, notification included", async () => {
  host.reset();
  const handlers = focusTimer.handlers;
  await handlers.load!(load("ko-KR"));
  shows("준비");
  shows("시작");
  shows("재설정");
  shows("25분 세션");
  shows("완료 0회");
  hides("Ready");
  assertEquals(host.lastRender.options.status?.tooltip, "집중 타이머 · 준비");
  const idleIds = actionIds();

  // An action carries no locale: it speaks the language of the last load.
  await sendAction(handlers, "start", NOW);
  shows("집중 중");
  shows("일시 정지");
  assert(
    strings(host.lastRender).some((text) => text.endsWith("에 끝남")),
    "no Korean end time",
  );

  await fireTimer(handlers, "focus-deadline", NOW + 26 * 60_000);
  shows("완료");
  shows("다시 시작");
  shows("집중 세션을 마쳤습니다. 한 번 더 할까요?");
  assertEquals(host.notifications.at(-1)?.title, "집중 세션 완료");

  // The stored state is language-free.
  const stored = host.storage.get("focus-state-v1") as { status: string };
  assertEquals(stored.status, "completed");
  assertEquals(idleIds, ["start", "reset"], "event ids");
});

Deno.test("Focus Timer keeps its English for English and unknown languages", async () => {
  for (const locale of ["en-US", "en", "fr-FR", ""]) {
    host.reset();
    await focusTimer.handlers.load!(load(locale));
    shows("Ready");
    shows("Start");
    shows("Reset");
    shows("25 minute session");
    shows("0 completed");
    hides("The countdown ring updates live while the popup is open.");
    assertEquals(
      host.lastRender.options.status?.tooltip,
      "Focus Timer · Ready",
      locale,
    );
    assertEquals(actionIds(), ["start", "reset"], "event ids");
  }
  await sendAction(focusTimer.handlers, "start", NOW);
  await fireTimer(focusTimer.handlers, "focus-deadline", NOW + 26 * 60_000);
  assertEquals(host.notifications.at(-1)?.title, "Focus session complete");
});

// MARK: Clipboard Shelf (a fake pbpaste: the real clipboard is never read)

Deno.test("Clipboard Shelf keeps collecting from its timer and keeps pins", async () => {
  host.reset();
  let clipboard = "first";
  host.exec = () => ({ stdout: clipboard });
  const handlers = clipboardShelf.handlers;
  await handlers.load!(load("en"));
  shows("first");
  shows("Collects every 5 s · secrets are skipped");

  // Copies made while the popup is closed arrive through the timer.
  const renders = host.renders.length;
  await fireTimer(handlers, "capture", NOW + 5_000);
  assertEquals(host.renders.length, renders, "an unchanged clipboard does not re-render");
  clipboard = "second";
  await fireTimer(handlers, "capture", NOW + 10_000);
  shows("second");
  shows("first");
  clipboard = "ghp_abcdefghijklmnopqrstuvwxyz0123456789";
  await fireTimer(handlers, "capture", NOW + 15_000);
  shows("A clipboard value that looked sensitive was not captured.");
  hides("ghp_abcdefghijklmnopqrstuvwxyz0123456789");

  const first = (host.storage.get("pins-v1") as unknown[] | undefined);
  assertEquals(first, undefined, "nothing stored before a pin");
  const pinId = JSON.stringify(host.lastRender.root).match(/"id":"(clip-[^"]+)"/)?.[1];
  await sendAction(handlers, "toggle-pin", NOW + 16_000, { id: pinId });
  const pins = host.storage.get("pins-v1") as { value: string }[];
  assertEquals(pins.length, 1);
  shows("1 pinned · pins are kept on this Mac");
});

Deno.test("Clipboard Shelf shortens long text without cutting an emoji in half", async () => {
  host.reset();
  host.exec = () => ({ stdout: `${"a".repeat(74)}😀${"b".repeat(20)}` });
  await clipboardShelf.handlers.load!(load("en-US"));
  const texts = strings(host.lastRender.root);
  assert(texts.includes(`${"a".repeat(74)}😀…`), `cut in half: ${JSON.stringify(texts)}`);
});

// MARK: Battery, Next Meeting

const PMSET =
  "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t80%; charging; 1:02 remaining present: true\n";

Deno.test("Battery labels and pmset's words read in Korean; the English is unchanged", async () => {
  host.reset();
  host.exec = () => ({ stdout: PMSET });
  await battery.handlers.load!(load("ko"));
  for (
    const text of ["충전량", "전원", "상태", "전원 어댑터", "충전 중", "80%"]
  ) shows(text);
  assertEquals(host.lastRender.options.status?.tooltip, "배터리 80% · 충전 중");

  host.reset();
  host.exec = () => ({ stdout: PMSET });
  await battery.handlers.load!(load("en-US"));
  for (const text of ["Charge", "Source", "State", "AC Power", "Charging"]) {
    shows(text);
  }
  assertEquals(
    host.lastRender.options.status?.tooltip,
    "Battery 80% · Charging",
  );
});
