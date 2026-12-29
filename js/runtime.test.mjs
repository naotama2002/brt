// runtime.js のテスト。node の vm で、URL のない（JavaScriptCore と同じ）環境を作って動かす。
//   node --test js/
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";
import * as nodeModule from "node:module";

const here = path.dirname(fileURLToPath(import.meta.url));
const runtimeSource = fs.readFileSync(path.join(here, "runtime.js"), "utf8");

function makeContext(nativeOverrides = {}) {
  const logs = [];
  const native = {
    log: (level, message) => logs.push({ level, message }),
    modifierKeys: () => ({ shift: false, option: false, command: false, control: false, capsLock: false, fn: false }),
    isAppRunning: () => false,
    systemInfo: () => ({ localizedName: "テストの Mac", name: "test.local" }),
    powerInfo: () => ({ isCharging: true, isConnected: true, percentage: 80 }),
    ...nativeOverrides,
  };
  const context = vm.createContext({ __native: native });
  vm.runInContext(runtimeSource, context, { filename: "runtime.js" });
  return { context, logs };
}

function load(configText, nativeOverrides, isTypeScript = false) {
  const { context, logs } = makeContext(nativeOverrides);
  vm.runInContext("var __module = { exports: {} }; var __finickyExports = {};", context);
  const prepared = context.__router.prepareSource(configText, isTypeScript);
  vm.runInContext(prepared, context, { filename: "finicky.js" });
  const result = JSON.parse(context.__router.useConfig(context.__finickyExports, context.__module));
  return {
    context,
    logs,
    result,
    route: (url, opener = null) => JSON.parse(context.__router.route(url, opener ? JSON.stringify(opener) : null)),
  };
}

test("JavaScriptCore と同じく、vm の中にはもともと URL がない", () => {
  const bare = vm.createContext({});
  assert.equal(vm.runInContext("typeof URL", bare), "undefined");
});

test("URL: 基本の分解", () => {
  const { context } = makeContext();
  const url = vm.runInContext('new URL("HTTPS://User:Pass@Example.COM:443/a/./b/../c?x=1&y=2#frag")', context);
  assert.equal(url.protocol, "https:");
  assert.equal(url.username, "User");
  assert.equal(url.password, "Pass");
  assert.equal(url.hostname, "example.com");
  assert.equal(url.port, "");
  assert.equal(url.host, "example.com");
  assert.equal(url.pathname, "/a/c");
  assert.equal(url.search, "?x=1&y=2");
  assert.equal(url.hash, "#frag");
  assert.equal(url.origin, "https://example.com");
  assert.equal(url.href, "https://User:Pass@example.com/a/c?x=1&y=2#frag");
});

test("URL: 末尾のスラッシュとポート", () => {
  const { context } = makeContext();
  const run = (code) => vm.runInContext(code, context);
  assert.equal(run('new URL("https://example.com").href'), "https://example.com/");
  assert.equal(run('new URL("http://example.com:8080/x").host'), "example.com:8080");
  assert.equal(run('new URL("http://example.com:080/x").port'), "");
  assert.throws(() => run('new URL("http://example.com:99999/")'));
  assert.throws(() => run('new URL("not a url")'));
  assert.throws(() => run('new URL("https://")'));
});

test("URL: mailto や tel などの // のない URL", () => {
  const { context } = makeContext();
  const run = (code) => vm.runInContext(code, context);
  assert.equal(run('new URL("mailto:someone@example.com?subject=hi").pathname'), "someone@example.com");
  assert.equal(run('new URL("mailto:someone@example.com?subject=hi").search'), "?subject=hi");
  assert.equal(run('new URL("mailto:someone@example.com").hostname'), "");
  assert.equal(run('new URL("tel:+81-3-0000-0000").href'), "tel:+81-3-0000-0000");
});

test("URL: file と相対 URL", () => {
  const { context } = makeContext();
  const run = (code) => vm.runInContext(code, context);
  assert.equal(run('new URL("file:///Users/me/a b.html").href'), "file:///Users/me/a%20b.html");
  assert.equal(run('new URL("../x?y", "https://example.com/a/b/c").href'), "https://example.com/a/x?y");
  assert.equal(run('new URL("/root", "https://example.com/a/b").href'), "https://example.com/root");
  assert.equal(run('new URL("//other.com/p", "https://example.com/a").href'), "https://other.com/p");
  assert.equal(run('new URL("#h", "https://example.com/a?q").href'), "https://example.com/a?q#h");
  assert.equal(run('URL.canParse("nope")'), false);
});

test("URL: 書き換え（setter）", () => {
  const { context } = makeContext();
  const href = vm.runInContext(
    `(() => {
      const u = new URL("http://x.com:8080/old?a=1#h");
      u.protocol = "https";
      u.host = "xcancel.com";
      u.pathname = "new path";
      u.search = "?b=2";
      u.hash = "";
      return u.href;
    })()`,
    context
  );
  // ポートを書かずに host を変えると、元のポートは残る（ブラウザの URL と同じ）
  assert.equal(href, "https://xcancel.com:8080/new%20path?b=2");

  const port = vm.runInContext(
    `(() => { const u = new URL("https://a.com:8443/"); u.port = "443"; return u.href; })()`,
    context
  );
  assert.equal(port, "https://a.com/");

  const hostKeepsPort = vm.runInContext(
    `(() => { const u = new URL("https://a.com:8443/p"); u.hostname = "b.com"; return u.href; })()`,
    context
  );
  assert.equal(hostKeepsPort, "https://b.com:8443/p");
});

test("URLSearchParams: URL とつながって変わる", () => {
  const { context } = makeContext();
  const href = vm.runInContext(
    `(() => {
      const u = new URL("https://example.com/p?utm_source=x&id=7&utm_medium=y&q=a+b");
      for (const key of [...u.searchParams.keys()]) {
        if (key.startsWith("utm_")) u.searchParams.delete(key);
      }
      u.searchParams.set("lang", "日本");
      return u.href + " | " + u.searchParams.get("q");
    })()`,
    context
  );
  assert.equal(href, "https://example.com/p?id=7&q=a+b&lang=%E6%97%A5%E6%9C%AC | a b");

  const empty = vm.runInContext(
    `(() => { const u = new URL("https://e.com/?a=1"); u.searchParams.delete("a"); return u.href; })()`,
    context
  );
  assert.equal(empty, "https://e.com/");

  const fromObject = vm.runInContext(`new URLSearchParams({ a: "1", b: "x y" }).toString()`, context);
  assert.equal(fromObject, "a=1&b=x+y");

  const sync = vm.runInContext(
    `(() => { const u = new URL("https://e.com/?a=1"); const p = u.searchParams; u.search = "?b=2"; return p.get("b"); })()`,
    context
  );
  assert.equal(sync, "2");
});

test("ワイルドカード: Finicky と同じ動き", () => {
  const { context } = makeContext();
  const match = (pattern, text) => context.__router.matchWildcard(pattern, text);
  assert.equal(match("example.com*", "https://example.com"), true);
  assert.equal(match("example.com*", "mailto:example.com"), true);
  assert.equal(match("example.com*", "https://example.com/path"), true);
  assert.equal(match("example.com*", "https://notexample.com"), false);
  assert.equal(match("*.example.com", "https://sub.example.com"), true);
  assert.equal(match("*.example.com", "https://example.com"), false);
  assert.equal(match("example.*/path", "https://example.org/path"), true);
  assert.equal(match("example.*/path", "https://example.com/other"), false);
  assert.equal(match("*.example.*/path/*", "https://sub.example.org/path/foo/bar"), true);
  assert.equal(match("example\\*.com", "https://example*.com"), true);
  assert.equal(match("example\\*.com", "https://example.com"), false);
  assert.equal(match("example.com/path?*", "https://example.com/path?query=123"), true);
  assert.equal(match("example.com/path?*", "https://example.com/path"), false);
  assert.equal(match("[invalid.pattern", "https://example.com"), false);
  assert.equal(match("https://example.com", "https://example.com"), true);
  assert.equal(match("https://example.com", "http://example.com"), false);
  assert.equal(match("*.google.*", "https://docs.google.co.uk"), true);
  assert.equal(match("*.google.*", "https://google.com"), false);
  assert.equal(match("https://*.github.io/*", "https://user1.github.io/repo"), true);
  assert.equal(match("https://*.github.io/*", "https://github.io/test"), false);
});

test("アプリ名・バンドル ID・パスの見分け", () => {
  const { context } = makeContext();
  const detect = (value) => context.__router.autodetectAppType(value);
  assert.equal(detect("Google Chrome"), "appName");
  assert.equal(detect("com.google.Chrome"), "bundleId");
  assert.equal(detect("/Applications/Firefox.app"), "path");
  assert.equal(detect("~/Applications/Arc.app"), "path");
  assert.equal(detect(null), "none");
});

test("振り分け: README の例", () => {
  const config = `
    export default {
      defaultBrowser: "Google Chrome",
      rewrite: [
        { match: "x.com/*", url: (url) => { url.host = "xcancel.com"; return url; } },
      ],
      handlers: [
        { match: "bsky.app/*", browser: "Firefox" },
        { match: ["google.com/*", "*.google.com*"], browser: "Google Chrome" },
      ],
    };
  `;
  const { result, route } = load(config);
  assert.deepEqual(result.problems, []);

  const x = route("https://x.com/someone/status/1");
  assert.equal(x.url, "https://xcancel.com/someone/status/1");
  assert.equal(x.browser.name, "Google Chrome");
  assert.equal(x.handlerIndex, null);
  assert.deepEqual(x.rewrites, [0]);

  const bsky = route("https://bsky.app/profile/a");
  assert.equal(bsky.browser.name, "Firefox");
  assert.equal(bsky.browser.appType, "appName");
  assert.equal(bsky.handlerIndex, 0);

  const mail = route("https://mail.google.com/mail/u/0");
  assert.equal(mail.handlerIndex, 1);
});

test("振り分け: 送り元アプリ・正規表現・プロファイル・オブジェクト指定", () => {
  const config = `
    export default {
      defaultBrowser: "Safari",
      handlers: [
        { match: (url, { opener }) => opener?.bundleId === "com.tinyspeck.slackmacgap", browser: "Google Chrome:Work" },
        { match: /^https:\\/\\/github\\.com\\/work-org\\//, browser: { name: "com.google.Chrome", profile: "Work", openInBackground: true } },
        { match: finicky.matchHostnames(["zoom.us", /\\.zoom\\.us$/]), browser: { name: "us.zoom.xos", appType: "bundleId" } },
        { match: "*.example.org/*", browser: null },
        { match: "linear.app/*", browser: { name: "/Applications/Linear.app", args: ["--flag"] } },
      ],
    };
  `;
  const { result, route } = load(config);
  assert.deepEqual(result.problems, []);

  const slack = route("https://anything.com/", { name: "Slack", bundleId: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app" });
  assert.equal(slack.browser.name, "Google Chrome");
  assert.equal(slack.browser.profile, "Work");
  assert.equal(slack.handlerIndex, 0);

  const gh = route("https://github.com/work-org/repo");
  assert.equal(gh.browser.name, "com.google.Chrome");
  assert.equal(gh.browser.appType, "appName");
  assert.equal(gh.browser.openInBackground, true);

  const zoom = route("https://abc.zoom.us/j/1");
  assert.equal(zoom.browser.appType, "bundleId");

  const blocked = route("https://www.example.org/x");
  assert.equal(blocked.browser.appType, "none");

  const linear = route("https://linear.app/team");
  assert.deepEqual(linear.browser.args, ["--flag"]);

  const other = route("https://other.com/");
  assert.equal(other.browser.name, "Safari");
  assert.equal(other.browser.openInBackground, null);
});

test("振り分け: 修飾キー・起動中のアプリ・電源・端末名", () => {
  const config = `
    export default {
      defaultBrowser: "Safari",
      handlers: [
        { match: () => finicky.getModifierKeys().option, browser: "Firefox" },
        { match: () => finicky.isAppRunning("Arc"), browser: "Arc" },
        { match: () => finicky.getPowerInfo().percentage === 80 && finicky.getSystemInfo().name === "test.local", browser: "Brave Browser" },
      ],
    };
  `;
  const optionDown = load(config, {
    modifierKeys: () => ({ option: true }),
  });
  assert.equal(optionDown.route("https://a.com/").browser.name, "Firefox");

  const arc = load(config, { isAppRunning: (name) => name === "Arc" });
  assert.equal(arc.route("https://a.com/").browser.name, "Arc");

  const power = load(config);
  assert.equal(power.route("https://a.com/").browser.name, "Brave Browser");
});

test("振り分け: 関数でブラウザを決める・文字列で書き換える", () => {
  const config = `
    export default {
      defaultBrowser: (url) => url.hostname.endsWith(".jp") ? "Firefox" : "Safari",
      rewrite: [
        { match: "http://*", url: (url) => { url.protocol = "https"; return url; } },
        { match: "*?utm_*", url: (url) => { for (const k of [...url.searchParams.keys()]) if (k.startsWith("utm_")) url.searchParams.delete(k); return url.href; } },
        { match: "old.example.com/*", url: "https://new.example.com/" },
      ],
    };
  `;
  const { route } = load(config);
  const jp = route("http://news.example.jp/a?utm_source=x&id=1");
  assert.equal(jp.url, "https://news.example.jp/a?id=1");
  assert.equal(jp.browser.name, "Firefox");
  assert.deepEqual(jp.rewrites, [0, 1]);

  const old = route("https://old.example.com/anything");
  assert.equal(old.url, "https://new.example.com/");
  assert.equal(old.browser.name, "Safari");
});

test("振り分け: ルールの関数がエラーを出したら既定のブラウザで開き、エラーを返す", () => {
  const config = `
    export default {
      defaultBrowser: "Safari",
      handlers: [
        { match: () => { throw new Error("壊れたルール"); }, browser: "Firefox" },
      ],
    };
  `;
  const { route } = load(config);
  const outcome = route("https://a.com/");
  assert.equal(outcome.browser.name, "Safari");
  assert.match(outcome.error, /壊れたルール/);
});

test("古い書き方（module.exports）も読める", () => {
  const { result, route, logs } = load(`module.exports = { defaultBrowser: "Firefox" };`);
  assert.deepEqual(result.problems, []);
  assert.equal(route("https://a.com/").browser.name, "Firefox");
  assert.ok(logs.some((entry) => entry.level === "warning" && entry.message.includes("module.exports")));
});

test("型のための import（複数行）を消し、行番号を保つ", () => {
  const { context } = makeContext();
  const source = `import type {
  BrowserHandler,
  FinickyConfig,
} from "/Applications/Finicky.app/Contents/Resources/finicky.d.ts";
// @ts-check
export const handler = { match: "a.com*", browser: "Firefox" };
export default { defaultBrowser: "Safari", handlers: [handler] };
`;
  const prepared = context.__router.prepareSource(source);
  assert.ok(!prepared.includes("import"));
  assert.ok(prepared.includes("__finickyExports.default = "));
  assert.equal(prepared.split("\n").length, source.split("\n").length + 1);
  assert.equal(prepared.split("\n")[5], "const handler = { match: \"a.com*\", browser: \"Firefox\" };");

  const loaded = load(source);
  assert.deepEqual(loaded.result.problems, []);
  assert.equal(loaded.route("https://a.com/x").browser.name, "Firefox");
});

test("別ファイルの import と export { } は分かりやすいエラーにする", () => {
  const { context } = makeContext();
  assert.throws(() => context.__router.prepareSource(`import foo from "./other.js"\nimport { a } from "./b.js"\nfoo(a`), /import/);
  assert.throws(() => context.__router.prepareSource(`const a = 1;\nexport { a };`), /export/);
});

test("設定の間違いを日本語で返す", () => {
  const { result } = load(`
    export default {
      handlers: [
        { match: 42, browser: "Firefox" },
        { match: "a.com*" },
        { match: "b.com*", browser: { profile: "x" } },
      ],
      rewrite: [{ match: "c.com*", url: 5 }],
      options: { logRequests: "yes", checkForUpdates: true, urlShorteners: ["bit.ly"], something: 1 },
    };
  `);
  assert.ok(result.problems.includes("defaultBrowser がありません"));
  assert.ok(result.problems.some((p) => p.startsWith("handlers[0].match")));
  assert.ok(result.problems.includes("handlers[1].browser がありません"));
  assert.ok(result.problems.some((p) => p.startsWith("handlers[2].browser")));
  assert.ok(result.problems.some((p) => p.startsWith("rewrite[0].url")));
  assert.ok(result.problems.some((p) => p.startsWith("options.logRequests")));
  assert.ok(result.warnings.some((w) => w.includes("checkForUpdates")));
  assert.ok(result.warnings.some((w) => w.includes("urlShorteners")));
  assert.ok(result.warnings.some((w) => w.includes("something")));
});

test("設定がなければエラー", () => {
  const { result } = load(`const a = 1;`);
  assert.equal(result.problems.length, 1);
});

test("options と概要", () => {
  const { context } = load(`export default { defaultBrowser: "Google Chrome:Personal", options: { hideIcon: true, keepRunning: false, logRequests: true }, handlers: [{ match: "a*", browser: "Safari" }] };`);
  assert.deepEqual(JSON.parse(context.__router.options()), { hideIcon: true, keepRunning: false, logRequests: true });
  assert.deepEqual(JSON.parse(context.__router.summary()), { handlers: 1, rewrites: 0, defaultBrowser: "Google Chrome（Personal）" });

  const defaults = load(`export default { defaultBrowser: "Safari" };`);
  assert.deepEqual(JSON.parse(defaults.context.__router.options()), { hideIcon: false, keepRunning: true, logRequests: false });
});

test("console.log は Swift 側に渡る", () => {
  const { logs } = load(`console.log("こんにちは", { a: 1 }, [1, 2]); export default { defaultBrowser: "Safari" };`);
  assert.ok(logs.some((entry) => entry.level === "info" && entry.message === 'こんにちは {"a":1} [1,2]'));
});

test("古い書き方の url.url / url.urlString / opener", () => {
  const { route, logs } = load(`
    export default {
      defaultBrowser: "Safari",
      handlers: [{ match: (url) => url.url.host === "a.com" && url.urlString.startsWith("https") && url.opener?.name === "Mail", browser: "Firefox" }],
    };
  `);
  assert.equal(route("https://a.com/", { name: "Mail", bundleId: "com.apple.mail", path: "/System/Applications/Mail.app" }).browser.name, "Firefox");
  assert.ok(logs.filter((entry) => entry.level === "warning").length >= 3);
});

const TS_CONFIG = `import type {
  BrowserHandler,
  FinickyConfig,
} from "/Applications/Finicky.app/Contents/Resources/finicky.d.ts";

type Profile = "仕事" | "個人";
interface Rule { host: string; profile: Profile }

const rules: Rule[] = [{ host: "github.com", profile: "仕事" }];

const handler: BrowserHandler = {
  match: (url: URL, { opener }) => {
    return url.host.includes("workplace");
  },
  browser: "Firefox",
};

function byRule(url: URL): Rule | undefined {
  return rules.find((rule: Rule) => rule.host === url.hostname);
}

export default {
  defaultBrowser: "Safari",
  rewrite: [
    { match: (url: URL) => url.protocol === "http:", url: (url: URL): URL => { url.protocol = "https"; return url; } },
  ],
  handlers: [
    handler,
    {
      match: (url: URL, { opener }: { opener: { bundleId: string } | null }): boolean =>
        opener?.bundleId === "com.tinyspeck.slackmacgap",
      browser: { name: "Google Chrome", profile: "仕事" } as const,
    },
    {
      match: (url: URL) => byRule(url) !== undefined,
      browser: (url: URL) => "Google Chrome:" + byRule(url)!.profile,
    },
  ],
} satisfies FinickyConfig;
`;

test("TypeScript の設定を読める", () => {
  const { result, route } = load(TS_CONFIG, undefined, true);
  assert.deepEqual(result.problems, []);
  assert.equal(route("https://workplace.example.com/").browser.name, "Firefox");
  const slack = route("https://a.com/", { name: "Slack", bundleId: "com.tinyspeck.slackmacgap", path: "" });
  assert.equal(slack.browser.profile, "仕事");
  const gh = route("http://github.com/x");
  assert.equal(gh.url, "https://github.com/x");
  assert.equal(gh.browser.name, "Google Chrome");
  assert.equal(gh.browser.profile, "仕事");
  assert.equal(route("https://other.com/").browser.name, "Safari");
});

test("TypeScript の型を外しても行と桁はずれない", () => {
  const { context } = makeContext();
  const stripped = context.__router.stripTypeScript(TS_CONFIG);
  assert.equal(stripped.length, TS_CONFIG.length);
  assert.deepEqual(
    stripped.split("\n").map((line) => line.length),
    TS_CONFIG.split("\n").map((line) => line.length)
  );
});

test("型のない JavaScript は TypeScript として読んでも変わらない", () => {
  const { context } = makeContext();
  for (const file of ["runtime.js", "runtime.test.mjs", "../examples/finicky.js"]) {
    const text = fs.readFileSync(path.join(here, file), "utf8");
    assert.equal(context.__router.stripTypeScript(text), text, file);
  }
});

test("enum など実行時の意味を持つ書き方は、行番号つきのエラーにする", () => {
  const { context } = makeContext();
  assert.throws(() => context.__router.stripTypeScript("const a = 1;\nenum Color { Red }"), /2 行目.*enum/);
});

test("node の型外し（stripTypeScriptTypes）と同じ結果になる", { skip: typeof nodeModule.stripTypeScriptTypes !== "function" }, () => {
  const { context } = makeContext();
  const samples = [
    TS_CONFIG,
    "const a: number = 1; const f = (x: string, {o}: {o?: number}): boolean => !!x;",
    "type A = string | number;\nconst x = 1;",
    "export type T = {\n  a: 1;\n  b: (x: string) => void;\n};\nexport interface J { k: string }\nexport default 1;",
    "const f = function name(a: string, b?: number): void { return; }",
    "const o = { m(a: string): boolean { return true; }, n: (u: URL): string | null => null }",
    "let z = (x as any).y; let w = q!.r; const c = [1] as const;",
    "const list: Array<string> = []; const m: Map<string, Map<string, number>> = new Map<string, Map<string, number>>();",
    "const r = /a:b/.test('x') ? 1 : 2; const t = `${1}:${2}`;",
    "function g(this: Window, x: number = 3 ? 1 : 2, ...rest: string[]): x is number { return true }",
    "const cb = (f: (a: string, b: number) => boolean, g: () => void) => f('a', 1);",
    "try { x() } catch (e: unknown) { console.log(e as Error) }",
    "const v = cond ? fn(a) : { b: 1 }; const w2 = cond ? (a) : b;",
    "const keys = Object.keys(obj) as Array<keyof typeof obj>;",
    "let n!: number; n = 1;",
    "const b = { name: 'x' } as const satisfies { name: string };",
    "import { type A, b } from './x';",
    "const fn2 = async (u: URL): Promise<boolean> => true;",
    "switch (x) { case 'a': y = b ? c : d; break; default: z(); }",
    "const f3 = () => ({ a: 1, b: c ? d : e });",
    "const x2 = y as unknown as string; new Promise<void>((resolve) => resolve());",
  ];
  const original = process.emitWarning;
  process.emitWarning = () => {};
  try {
    for (const sample of samples) {
      // node は全角文字を消した跡を U+2002 で埋めるので、普通の空白に直して比べる
      const expected = nodeModule.stripTypeScriptTypes(sample).replace(/\u2002/g, " ");
      assert.equal(context.__router.stripTypeScript(sample), expected, sample);
    }
  } finally {
    process.emitWarning = original;
  }
});
