// このファイルは ./scripts/embed-runtime.sh が js/runtime.js から作ります。直接編集しないでください。
// swiftlint:disable all

enum RuntimeScript {
    static let source = ##"""
// ブラウザ振り分けの JavaScript 実行部分。
//
// JavaScriptCore（macOS 標準）の中で動かす。JavaScriptCore には URL クラスがないので、
// ここで最小限の URL / URLSearchParams を用意する。振り分けのルールの意味（ワイルドカード、
// 書き換え、ブラウザ指定）は Finicky v4（MIT ライセンス）の設定 API に合わせている。
//
// Swift 側からは globalThis.__native を通して次の関数を渡す:
//   log(level, message) / modifierKeys() / isAppRunning(name) / systemInfo() / powerInfo()
//
// このファイルを変えたら ./scripts/embed-runtime.sh で Swift ファイルを作り直す。
(function (global) {
  "use strict";

  const native = global.__native || {
    log: function () {},
    modifierKeys: function () {
      return { shift: false, option: false, command: false, control: false, capsLock: false, fn: false };
    },
    isAppRunning: function () {
      return false;
    },
    systemInfo: function () {
      return { localizedName: "", name: "" };
    },
    powerInfo: function () {
      return { isCharging: false, isConnected: false, percentage: -1 };
    },
  };

  // ---------------------------------------------------------------------------
  // console
  // ---------------------------------------------------------------------------

  function formatValue(value) {
    if (typeof value === "string") return value;
    if (value instanceof Error) return value.message + (value.stack ? "\n" + value.stack : "");
    if (value === undefined) return "undefined";
    if (typeof value === "function") return "[function " + (value.name || "anonymous") + "]";
    if (value instanceof RegExp) return String(value);
    if (typeof value === "object" && value !== null && typeof value.href === "string" && value instanceof URLClass) {
      return value.href;
    }
    try {
      const json = JSON.stringify(value);
      return json === undefined ? String(value) : json;
    } catch (e) {
      return String(value);
    }
  }

  function makeLogger(level) {
    return function () {
      const parts = [];
      for (let i = 0; i < arguments.length; i++) parts.push(formatValue(arguments[i]));
      native.log(level, parts.join(" "));
    };
  }

  global.console = {
    log: makeLogger("info"),
    info: makeLogger("info"),
    debug: makeLogger("debug"),
    warn: makeLogger("warning"),
    error: makeLogger("error"),
  };

  // ---------------------------------------------------------------------------
  // URL / URLSearchParams（JavaScriptCore にないので用意する）
  // ---------------------------------------------------------------------------

  const SPECIAL_PORTS = { "http:": "80", "https:": "443", "ftp:": "21", "ws:": "80", "wss:": "443", "file:": "" };

  function isSpecial(protocol) {
    return Object.prototype.hasOwnProperty.call(SPECIAL_PORTS, protocol);
  }

  const C0_SPACE = "\\u0000-\\u0020\\u007F-\\u{10FFFF}";
  const PATH_ENCODE = new RegExp("[" + C0_SPACE + '"<>`{}]', "gu");
  const QUERY_ENCODE = new RegExp("[" + C0_SPACE + '"<>]', "gu");
  const SPECIAL_QUERY_ENCODE = new RegExp("[" + C0_SPACE + "\"'<>]", "gu");
  const FRAGMENT_ENCODE = new RegExp("[" + C0_SPACE + '"<>`]', "gu");
  const USERINFO_ENCODE = new RegExp("[" + C0_SPACE + '"#<>?`{}/:;=@\\[\\\\\\]^|]', "gu");
  const FORBIDDEN_HOST = /[\u0000\t\n\r #/:<>?@[\\\]^|]/;

  function percentEncode(text, pattern) {
    return String(text).replace(pattern, function (ch) {
      const code = ch.charCodeAt(0);
      if (ch.length === 1 && code < 0x80) {
        return "%" + (code < 16 ? "0" : "") + code.toString(16).toUpperCase();
      }
      try {
        return encodeURIComponent(ch);
      } catch (e) {
        return "";
      }
    });
  }

  function invalid(input) {
    return new TypeError("URL として読めません: " + input);
  }

  function normalizePort(port, protocol, input) {
    if (port === "") return "";
    if (!/^\d+$/.test(port)) throw invalid(input);
    const number = Number(port);
    if (number > 65535) throw invalid(input);
    const text = String(number);
    return SPECIAL_PORTS[protocol] === text ? "" : text;
  }

  // 日本語などのドメイン名を xn-- の形（Punycode, RFC 3492）にする。
  function punycodeEncode(label) {
    const base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700;
    const codePoints = Array.from(label).map(function (ch) {
      return ch.codePointAt(0);
    });
    let output = codePoints
      .filter(function (cp) {
        return cp < 0x80;
      })
      .map(function (cp) {
        return String.fromCharCode(cp);
      })
      .join("");
    const basicLength = output.length;
    let handled = basicLength;
    if (basicLength > 0) output += "-";
    let n = 128, delta = 0, bias = 72;
    const digit = function (d) {
      return String.fromCharCode(d + 22 + 75 * (d < 26 ? 1 : 0));
    };
    const adapt = function (deltaValue, numPoints, firstTime) {
      let k = 0;
      deltaValue = firstTime ? Math.floor(deltaValue / damp) : deltaValue >> 1;
      deltaValue += Math.floor(deltaValue / numPoints);
      while (deltaValue > ((base - tMin) * tMax) >> 1) {
        deltaValue = Math.floor(deltaValue / (base - tMin));
        k += base;
      }
      return k + Math.floor(((base - tMin + 1) * deltaValue) / (deltaValue + skew));
    };
    while (handled < codePoints.length) {
      let m = Infinity;
      for (const cp of codePoints) if (cp >= n && cp < m) m = cp;
      delta += (m - n) * (handled + 1);
      n = m;
      for (const cp of codePoints) {
        if (cp < n) delta++;
        if (cp === n) {
          let q = delta;
          for (let k = base; ; k += base) {
            const t = k <= bias ? tMin : k >= bias + tMax ? tMax : k - bias;
            if (q < t) break;
            output += digit(t + ((q - t) % (base - t)));
            q = Math.floor((q - t) / (base - t));
          }
          output += digit(q);
          bias = adapt(delta, handled + 1, handled === basicLength);
          delta = 0;
          handled++;
        }
      }
      delta++;
      n++;
    }
    return output;
  }

  function domainToASCII(host) {
    if (/^[\u0000-\u007F]*$/.test(host)) return host;
    return host
      .normalize("NFKC")
      .toLowerCase()
      .split(/[.\u3002\uFF0E\uFF61]/)
      .map(function (label) {
        return /^[\u0000-\u007F]*$/.test(label) ? label : "xn--" + punycodeEncode(label);
      })
      .join(".");
  }

  function parseHost(text, special, input) {
    if (text.startsWith("[")) {
      if (!/^\[[0-9A-Fa-f:.]+\]$/.test(text)) throw invalid(input);
      return text.toLowerCase();
    }
    let host = text;
    if (special) {
      try {
        host = decodeURIComponent(host);
      } catch (e) {
        throw invalid(input);
      }
      host = domainToASCII(host.toLowerCase());
    }
    if (FORBIDDEN_HOST.test(host)) throw invalid(input);
    if (!special) host = percentEncode(host, PATH_ENCODE);
    return host;
  }

  function normalizePath(path, special) {
    if (special) path = path.replace(/\\/g, "/");
    const segments = path.split("/");
    const output = [];
    for (let i = 0; i < segments.length; i++) {
      const segment = segments[i];
      const lower = segment.toLowerCase();
      const isLast = i === segments.length - 1;
      if (i === 0 && segment === "") continue;
      if (lower === "." || lower === "%2e") {
        if (isLast) output.push("");
        continue;
      }
      if (lower === ".." || lower === ".%2e" || lower === "%2e." || lower === "%2e%2e") {
        output.pop();
        if (isLast) output.push("");
        continue;
      }
      output.push(percentEncode(segment, PATH_ENCODE));
    }
    const joined = "/" + output.join("/");
    if (!special && path === "") return "";
    return joined;
  }

  function parseAbsolute(rawInput) {
    let input = String(rawInput)
      .replace(/^[\u0000-\u0020]+|[\u0000-\u0020]+$/g, "")
      .replace(/[\t\n\r]/g, "");
    const match = /^([a-zA-Z][a-zA-Z0-9+.\-]*):([\s\S]*)$/.exec(input);
    if (!match) return null;

    const record = {
      protocol: match[1].toLowerCase() + ":",
      username: "",
      password: "",
      hostname: "",
      port: "",
      hasAuthority: false,
      opaque: false,
      pathname: "",
      query: null,
      fragment: null,
    };
    const special = isSpecial(record.protocol);
    let rest = match[2];

    const hashIndex = rest.indexOf("#");
    if (hashIndex >= 0) {
      record.fragment = percentEncode(rest.slice(hashIndex + 1), FRAGMENT_ENCODE);
      rest = rest.slice(0, hashIndex);
    }

    if (special) rest = rest.replace(/\\/g, "/");

    const hasSlashes = special ? true : rest.startsWith("//");
    if (!hasSlashes) {
      // mailto: や tel: など、// のない URL
      const queryIndex = rest.indexOf("?");
      if (queryIndex >= 0) {
        record.query = percentEncode(rest.slice(queryIndex + 1), QUERY_ENCODE);
        rest = rest.slice(0, queryIndex);
      }
      record.opaque = true;
      record.pathname = rest.replace(/[\u0000-\u001F\u007F-\u{10FFFF}]/gu, function (ch) {
        return encodeURIComponent(ch);
      });
      return record;
    }

    const slashes = /^\/*/.exec(rest)[0].length;
    rest = rest.slice(slashes);
    if (record.protocol === "file:" && slashes !== 2) {
      // file:///path（ホストなし）
      rest = "/" + rest;
    }
    let authorityEnd = rest.search(/[/?]/);
    if (authorityEnd < 0) authorityEnd = rest.length;
    const authority = rest.slice(0, authorityEnd);
    rest = rest.slice(authorityEnd);

    const queryIndex = rest.indexOf("?");
    let path = rest;
    if (queryIndex >= 0) {
      record.query = percentEncode(rest.slice(queryIndex + 1), special ? SPECIAL_QUERY_ENCODE : QUERY_ENCODE);
      path = rest.slice(0, queryIndex);
    }

    record.hasAuthority = true;
    let hostPort = authority;
    const at = authority.lastIndexOf("@");
    if (at >= 0) {
      const userinfo = authority.slice(0, at);
      hostPort = authority.slice(at + 1);
      const colon = userinfo.indexOf(":");
      if (colon >= 0) {
        record.username = percentEncode(userinfo.slice(0, colon), USERINFO_ENCODE);
        record.password = percentEncode(userinfo.slice(colon + 1), USERINFO_ENCODE);
      } else {
        record.username = percentEncode(userinfo, USERINFO_ENCODE);
      }
    }

    let hostText = hostPort;
    let portText = "";
    if (hostPort.startsWith("[")) {
      const close = hostPort.indexOf("]");
      if (close < 0) throw invalid(input);
      hostText = hostPort.slice(0, close + 1);
      const after = hostPort.slice(close + 1);
      if (after !== "") {
        if (after[0] !== ":") throw invalid(input);
        portText = after.slice(1);
      }
    } else {
      const colon = hostPort.lastIndexOf(":");
      if (colon >= 0) {
        hostText = hostPort.slice(0, colon);
        portText = hostPort.slice(colon + 1);
      }
    }

    record.hostname = parseHost(hostText, special, input);
    record.port = normalizePort(portText, record.protocol, input);
    if (special && record.protocol !== "file:" && record.hostname === "") throw invalid(input);
    if (record.protocol === "file:") {
      record.username = "";
      record.password = "";
      record.port = "";
      if (record.hostname === "localhost") record.hostname = "";
    }

    record.pathname = normalizePath(path, special);
    return record;
  }

  function authorityString(record) {
    if (!record.hasAuthority) return "";
    let text = "//";
    if (record.username !== "" || record.password !== "") {
      text += record.username;
      if (record.password !== "") text += ":" + record.password;
      text += "@";
    }
    text += record.hostname;
    if (record.port !== "") text += ":" + record.port;
    return text;
  }

  function serialize(record, withoutFragment) {
    let text = record.protocol + authorityString(record) + record.pathname;
    if (record.query !== null) text += "?" + record.query;
    if (!withoutFragment && record.fragment !== null) text += "#" + record.fragment;
    return text;
  }

  function parseWithBase(input, base) {
    const absolute = parseAbsolute(input);
    if (absolute) return absolute;
    if (base === undefined) throw invalid(input);

    const baseRecord = base instanceof URLClass ? base._record : parseWithBase(String(base));
    let relative = String(input).replace(/^[\u0000-\u0020]+|[\u0000-\u0020]+$/g, "").replace(/[\t\n\r]/g, "");
    const special = isSpecial(baseRecord.protocol);
    if (special) relative = relative.replace(/\\/g, "/");

    if (baseRecord.opaque) {
      if (relative.startsWith("#")) return parseAbsolute(serialize(baseRecord, true) + relative);
      throw invalid(input);
    }

    let combined;
    if (relative === "") {
      combined = serialize(baseRecord, true);
    } else if (relative.startsWith("//")) {
      combined = baseRecord.protocol + relative;
    } else if (relative.startsWith("/")) {
      combined = baseRecord.protocol + authorityString(baseRecord) + relative;
    } else if (relative.startsWith("?")) {
      combined = baseRecord.protocol + authorityString(baseRecord) + baseRecord.pathname + relative;
    } else if (relative.startsWith("#")) {
      combined = serialize(baseRecord, true) + relative;
    } else {
      const directory = baseRecord.pathname.slice(0, baseRecord.pathname.lastIndexOf("/") + 1) || "/";
      combined = baseRecord.protocol + authorityString(baseRecord) + directory + relative;
    }
    const result = parseAbsolute(combined);
    if (!result) throw invalid(input);
    return result;
  }

  function formEncode(text) {
    return encodeURIComponent(text)
      .replace(/%20/g, "+")
      .replace(/[!'()~]/g, function (ch) {
        return "%" + ch.charCodeAt(0).toString(16).toUpperCase();
      });
  }

  function formDecode(text) {
    const replaced = text.replace(/\+/g, " ");
    try {
      return decodeURIComponent(replaced);
    } catch (e) {
      return replaced.replace(/%([0-9A-Fa-f]{2})/g, function (whole, hex) {
        const code = parseInt(hex, 16);
        return code < 0x80 ? String.fromCharCode(code) : whole;
      });
    }
  }

  class SearchParamsClass {
    constructor(init) {
      this._list = [];
      this._url = null;
      if (init === undefined || init === null) return;
      if (init instanceof SearchParamsClass) {
        this._list = init._list.map(function (pair) {
          return [pair[0], pair[1]];
        });
      } else if (typeof init === "object") {
        if (typeof init[Symbol.iterator] === "function") {
          for (const pair of init) {
            const items = Array.from(pair);
            if (items.length !== 2) throw new TypeError("URLSearchParams の初期値は [名前, 値] の組にしてください");
            this._list.push([String(items[0]), String(items[1])]);
          }
        } else {
          for (const key of Object.keys(init)) this._list.push([key, String(init[key])]);
        }
      } else {
        this._parse(String(init));
      }
    }

    _parse(text) {
      this._list = [];
      if (text.startsWith("?")) text = text.slice(1);
      for (const part of text.split("&")) {
        if (part === "") continue;
        const equals = part.indexOf("=");
        const name = equals >= 0 ? part.slice(0, equals) : part;
        const value = equals >= 0 ? part.slice(equals + 1) : "";
        this._list.push([formDecode(name), formDecode(value)]);
      }
    }

    _update() {
      if (!this._url) return;
      const text = this.toString();
      this._url._record.query = text === "" ? null : text;
    }

    get size() {
      return this._list.length;
    }

    append(name, value) {
      this._list.push([String(name), String(value)]);
      this._update();
    }

    delete(name, value) {
      name = String(name);
      const hasValue = arguments.length > 1 && value !== undefined;
      this._list = this._list.filter(function (pair) {
        return !(pair[0] === name && (!hasValue || pair[1] === String(value)));
      });
      this._update();
    }

    get(name) {
      name = String(name);
      for (const pair of this._list) if (pair[0] === name) return pair[1];
      return null;
    }

    getAll(name) {
      name = String(name);
      return this._list
        .filter(function (pair) {
          return pair[0] === name;
        })
        .map(function (pair) {
          return pair[1];
        });
    }

    has(name, value) {
      name = String(name);
      const hasValue = arguments.length > 1 && value !== undefined;
      return this._list.some(function (pair) {
        return pair[0] === name && (!hasValue || pair[1] === String(value));
      });
    }

    set(name, value) {
      name = String(name);
      value = String(value);
      let found = false;
      const next = [];
      for (const pair of this._list) {
        if (pair[0] === name) {
          if (!found) {
            next.push([name, value]);
            found = true;
          }
        } else {
          next.push(pair);
        }
      }
      if (!found) next.push([name, value]);
      this._list = next;
      this._update();
    }

    sort() {
      const indexed = this._list.map(function (pair, index) {
        return { pair: pair, index: index };
      });
      indexed.sort(function (a, b) {
        if (a.pair[0] < b.pair[0]) return -1;
        if (a.pair[0] > b.pair[0]) return 1;
        return a.index - b.index;
      });
      this._list = indexed.map(function (item) {
        return item.pair;
      });
      this._update();
    }

    forEach(callback, thisArg) {
      for (const pair of this._list.slice()) callback.call(thisArg, pair[1], pair[0], this);
    }

    keys() {
      return this._list.map(function (pair) {
        return pair[0];
      })[Symbol.iterator]();
    }

    values() {
      return this._list.map(function (pair) {
        return pair[1];
      })[Symbol.iterator]();
    }

    entries() {
      return this._list.map(function (pair) {
        return [pair[0], pair[1]];
      })[Symbol.iterator]();
    }

    [Symbol.iterator]() {
      return this.entries();
    }

    toString() {
      return this._list
        .map(function (pair) {
          return formEncode(pair[0]) + "=" + formEncode(pair[1]);
        })
        .join("&");
    }
  }

  class URLClass {
    constructor(url, base) {
      if (url instanceof URLClass) url = url.href;
      this._record = parseWithBase(String(url), base);
      this._searchParams = null;
    }

    static canParse(url, base) {
      try {
        new URLClass(url, base);
        return true;
      } catch (e) {
        return false;
      }
    }

    _syncSearchParams() {
      if (this._searchParams) this._searchParams._parse(this._record.query || "");
    }

    get href() {
      return serialize(this._record, false);
    }

    set href(value) {
      this._record = parseWithBase(String(value));
      this._syncSearchParams();
    }

    get origin() {
      const record = this._record;
      if (isSpecial(record.protocol) && record.protocol !== "file:") {
        return record.protocol + "//" + this.host;
      }
      return "null";
    }

    get protocol() {
      return this._record.protocol;
    }

    set protocol(value) {
      const scheme = String(value).replace(/:.*$/, "").toLowerCase();
      if (!/^[a-z][a-z0-9+.\-]*$/.test(scheme)) return;
      const next = scheme + ":";
      if (isSpecial(next) !== isSpecial(this._record.protocol)) return;
      this._record.protocol = next;
      if (this._record.port === SPECIAL_PORTS[next]) this._record.port = "";
    }

    get username() {
      return this._record.username;
    }

    set username(value) {
      if (!this._record.hasAuthority || this._record.hostname === "" || this._record.protocol === "file:") return;
      this._record.username = percentEncode(String(value), USERINFO_ENCODE);
    }

    get password() {
      return this._record.password;
    }

    set password(value) {
      if (!this._record.hasAuthority || this._record.hostname === "" || this._record.protocol === "file:") return;
      this._record.password = percentEncode(String(value), USERINFO_ENCODE);
    }

    get host() {
      return this._record.hostname + (this._record.port !== "" ? ":" + this._record.port : "");
    }

    set host(value) {
      if (this._record.opaque) return;
      const text = String(value);
      let hostText = text;
      let portText = null;
      if (!text.startsWith("[")) {
        const colon = text.lastIndexOf(":");
        if (colon >= 0) {
          hostText = text.slice(0, colon);
          portText = text.slice(colon + 1);
        }
      } else {
        const close = text.indexOf("]");
        if (close >= 0 && text[close + 1] === ":") {
          hostText = text.slice(0, close + 1);
          portText = text.slice(close + 2);
        }
      }
      try {
        const special = isSpecial(this._record.protocol);
        const hostname = parseHost(hostText, special, text);
        if (special && this._record.protocol !== "file:" && hostname === "") return;
        this._record.hostname = hostname;
        this._record.hasAuthority = true;
        if (portText !== null && /^\d*$/.test(portText)) {
          this._record.port = normalizePort(portText, this._record.protocol, text);
        }
      } catch (e) {
        // ブラウザと同じく、読めない値は無視する
      }
    }

    get hostname() {
      return this._record.hostname;
    }

    set hostname(value) {
      if (this._record.opaque) return;
      try {
        const special = isSpecial(this._record.protocol);
        const hostname = parseHost(String(value), special, String(value));
        if (special && this._record.protocol !== "file:" && hostname === "") return;
        this._record.hostname = hostname;
        this._record.hasAuthority = true;
      } catch (e) {
        // 無視する
      }
    }

    get port() {
      return this._record.port;
    }

    set port(value) {
      if (!this._record.hasAuthority || this._record.hostname === "" || this._record.protocol === "file:") return;
      const text = String(value);
      if (text === "") {
        this._record.port = "";
        return;
      }
      const digits = /^\d+/.exec(text);
      if (!digits) return;
      if (Number(digits[0]) > 65535) return;
      this._record.port = normalizePort(digits[0], this._record.protocol, text);
    }

    get pathname() {
      return this._record.pathname;
    }

    set pathname(value) {
      if (this._record.opaque) return;
      const special = isSpecial(this._record.protocol);
      let text = String(value);
      if (special && !text.startsWith("/") && !text.startsWith("\\")) text = "/" + text;
      if (!special && text !== "" && !text.startsWith("/")) text = "/" + text;
      this._record.pathname = normalizePath(text, special);
    }

    get search() {
      const query = this._record.query;
      return query ? "?" + query : "";
    }

    set search(value) {
      let text = String(value);
      if (text === "") {
        this._record.query = null;
      } else {
        if (text.startsWith("?")) text = text.slice(1);
        const special = isSpecial(this._record.protocol);
        this._record.query = percentEncode(text, special ? SPECIAL_QUERY_ENCODE : QUERY_ENCODE);
      }
      this._syncSearchParams();
    }

    get searchParams() {
      if (!this._searchParams) {
        this._searchParams = new SearchParamsClass(this._record.query || "");
        this._searchParams._url = this;
      }
      return this._searchParams;
    }

    get hash() {
      const fragment = this._record.fragment;
      return fragment ? "#" + fragment : "";
    }

    set hash(value) {
      let text = String(value);
      if (text === "") {
        this._record.fragment = null;
        return;
      }
      if (text.startsWith("#")) text = text.slice(1);
      this._record.fragment = percentEncode(text, FRAGMENT_ENCODE);
    }

    toString() {
      return this.href;
    }

    toJSON() {
      return this.href;
    }
  }

  if (typeof global.URL === "undefined") {
    Object.defineProperty(URLClass, "name", { value: "URL" });
    Object.defineProperty(SearchParamsClass, "name", { value: "URLSearchParams" });
    global.URL = URLClass;
    global.URLSearchParams = SearchParamsClass;
  }
  const URLImpl = global.URL;

  // ---------------------------------------------------------------------------
  // 振り分け（Finicky v4 の設定 API に合わせる）
  // ---------------------------------------------------------------------------

  // Finicky v4 との互換用に、古い書き方のプロパティを持つ URL。
  class FinickyURL extends URLImpl {
    constructor(url, opener) {
      super(url);
      Object.defineProperty(this, "_opener", { value: opener || null, enumerable: false, writable: true });
    }

    get urlString() {
      console.warn("url.urlString は古い書き方です。url.href を使ってください。");
      return this.href;
    }

    get url() {
      console.warn("url.url は古い書き方です。URL のプロパティ（url.host など）を直接使ってください。");
      return toLegacyObject(this);
    }

    get opener() {
      console.warn("url.opener は古い書き方です。関数の2つ目の引数の opener を使ってください。");
      return this._opener;
    }

    get keys() {
      throw new Error("url.keys は使えません。finicky.getModifierKeys() を使ってください。");
    }
  }

  function toLegacyObject(url) {
    return {
      username: url.username,
      host: url.hostname,
      protocol: url.protocol.replace(":", ""),
      pathname: url.pathname,
      search: url.search.replace("?", ""),
      password: url.password,
      port: url.port ? parseInt(url.port, 10) : undefined,
      hash: url.hash.replace("#", ""),
    };
  }

  function isLegacyObject(value) {
    if (!value || typeof value !== "object") return false;
    const optionalString = function (key) {
      return value[key] === undefined || typeof value[key] === "string";
    };
    return (
      typeof value.host === "string" &&
      optionalString("username") &&
      optionalString("protocol") &&
      optionalString("pathname") &&
      optionalString("search") &&
      optionalString("password") &&
      optionalString("hash") &&
      (value.port === undefined || typeof value.port === "number")
    );
  }

  function legacyObjectToString(value) {
    const protocol = value.protocol ? value.protocol.replace(":", "") : "https";
    const username = value.username || "";
    const password = value.password ? ":" + value.password : "";
    const at = value.username || value.password ? "@" : "";
    const port = value.port ? ":" + value.port : "";
    const search = value.search ? "?" + value.search : "";
    const hash = value.hash ? "#" + value.hash : "";
    return protocol + "://" + username + password + at + value.host + port + (value.pathname || "") + search + hash;
  }

  function matchWildcard(pattern, text) {
    try {
      if (pattern.indexOf("*") < 0) return pattern === text;

      const PLACEHOLDER = "\u0000";
      let escaped = pattern.replace(/\\\*/g, PLACEHOLDER).replace(/[.+?^${}()|[\]\\]/g, "\\$&");

      if (!/^\w+:/.test(pattern)) {
        if (!pattern.startsWith("*")) {
          escaped = "(?:https?:|ftp:|mailto:|file:|tel:|sms:|data:)?(?:\\/\\/)?" + escaped;
        }
      } else {
        escaped = escaped.replace(/\//g, "\\/");
        if (escaped.endsWith("\\/\\/")) escaped += ".*";
      }

      const regexText = escaped.replace(/\*/g, ".*?").replace(new RegExp(PLACEHOLDER, "g"), "\\*");
      return new RegExp("^" + regexText + "$").test(text);
    } catch (e) {
      console.warn("ワイルドカードの書き方が読めません:", pattern);
      return false;
    }
  }

  function isMatch(matcher, url, options) {
    if (Array.isArray(matcher)) {
      return matcher.some(function (item) {
        return isMatch(item, url, options);
      });
    }
    if (typeof matcher === "string") {
      if (matcher === "") return false;
      return matchWildcard(matcher, url.href);
    }
    if (matcher instanceof RegExp) {
      matcher.lastIndex = 0;
      return matcher.test(url.href);
    }
    if (typeof matcher === "function") {
      return Boolean(matcher(url, options));
    }
    return false;
  }

  function rewriteUrl(spec, url, options, depth) {
    if ((depth || 0) > 10) throw new Error("書き換えの関数が関数を返し続けています");
    if (spec instanceof FinickyURL) return spec;
    if (typeof spec === "string") return new FinickyURL(spec, options.opener);
    if (typeof spec === "function") return rewriteUrl(spec(url, options), url, options, (depth || 0) + 1);
    if (spec instanceof URLImpl) return new FinickyURL(spec.href, options.opener);
    if (isLegacyObject(spec)) return new FinickyURL(legacyObjectToString(spec), options.opener);
    return url;
  }

  function autodetectAppType(app) {
    if (app === null) return "none";
    if (/^[a-zA-Z0-9 ]+$/.test(app)) return "appName";
    if (/^[a-zA-Z0-9.-]+$/.test(app)) return "bundleId";
    if (/^(~?(?:\/[^/\n]+)+\/[^/\n]+\.app)$/.test(app)) return "path";
    return "appName";
  }

  const APP_TYPES = ["appName", "bundleId", "path", "none"];

  function browserProblem(value) {
    if (value === null || typeof value === "string" || typeof value === "function") return null;
    if (typeof value !== "object") return "文字列・オブジェクト・関数・null のどれかにしてください";
    if (typeof value.name !== "string") return "name に文字列でアプリ名を書いてください";
    if (value.appType !== undefined && APP_TYPES.indexOf(value.appType) < 0) {
      return "appType は appName・bundleId・path・none のどれかにしてください";
    }
    if (value.openInBackground !== undefined && typeof value.openInBackground !== "boolean") {
      return "openInBackground は true か false にしてください";
    }
    if (value.profile !== undefined && typeof value.profile !== "string") return "profile は文字列にしてください";
    if (
      value.args !== undefined &&
      !(Array.isArray(value.args) &&
        value.args.every(function (item) {
          return typeof item === "string";
        }))
    ) {
      return "args は文字列の配列にしてください";
    }
    return null;
  }

  function resolveBrowser(spec, url, options) {
    const value = typeof spec === "function" ? spec(url, options) : spec;
    if (value === undefined) throw new Error("ブラウザの指定が undefined です。文字列・オブジェクト・null のどれかを返してください");
    if (typeof value === "function") throw new Error("ブラウザの関数が関数を返しました");
    const problem = browserProblem(value);
    if (problem) throw new Error("ブラウザの指定が正しくありません: " + problem);

    const result = { name: "", appType: "appName", openInBackground: null, profile: "", args: [], url: url.href };
    if (value === null) {
      result.appType = "none";
      return result;
    }
    if (typeof value === "string") {
      const colon = value.indexOf(":");
      const name = colon >= 0 ? value.slice(0, colon) : value;
      const profile = colon >= 0 ? value.slice(colon + 1).split(":")[0] : "";
      result.name = name;
      result.appType = autodetectAppType(name);
      result.profile = profile;
      return result;
    }
    result.name = value.name;
    if (value.appType !== undefined) result.appType = value.appType;
    if (value.openInBackground !== undefined) result.openInBackground = value.openInBackground;
    if (value.profile !== undefined) result.profile = value.profile;
    if (value.args !== undefined) result.args = value.args.slice();
    return result;
  }

  function matcherProblem(value) {
    const check = function (item) {
      return typeof item === "string" || item instanceof RegExp || typeof item === "function";
    };
    if (Array.isArray(value)) {
      return value.every(check) ? null : "配列の中身は文字列・正規表現・関数にしてください";
    }
    return check(value) ? null : "文字列・正規表現・関数（またはその配列）にしてください";
  }

  const KNOWN_OPTIONS = ["urlShorteners", "logRequests", "checkForUpdates", "keepRunning", "hideIcon"];

  function validateConfig(config) {
    const problems = [];
    const warnings = [];
    if (!config || typeof config !== "object") {
      problems.push("設定が見つかりません。export default { ... } で設定を書いてください");
      return { problems: problems, warnings: warnings };
    }
    if (!("defaultBrowser" in config) || config.defaultBrowser === undefined) {
      problems.push("defaultBrowser がありません");
    } else {
      const problem = browserProblem(config.defaultBrowser);
      if (problem) problems.push("defaultBrowser: " + problem);
    }

    if (config.handlers !== undefined) {
      if (!Array.isArray(config.handlers)) {
        problems.push("handlers は配列にしてください");
      } else {
        config.handlers.forEach(function (handler, index) {
          const where = "handlers[" + index + "]";
          if (!handler || typeof handler !== "object") {
            problems.push(where + ": { match, browser } の形にしてください");
            return;
          }
          const matchProblem = matcherProblem(handler.match);
          if (matchProblem) problems.push(where + ".match: " + matchProblem);
          if (handler.browser === undefined) {
            problems.push(where + ".browser がありません");
          } else {
            const problem = browserProblem(handler.browser);
            if (problem) problems.push(where + ".browser: " + problem);
          }
        });
      }
    }

    if (config.rewrite !== undefined) {
      if (!Array.isArray(config.rewrite)) {
        problems.push("rewrite は配列にしてください");
      } else {
        config.rewrite.forEach(function (rule, index) {
          const where = "rewrite[" + index + "]";
          if (!rule || typeof rule !== "object") {
            problems.push(where + ": { match, url } の形にしてください");
            return;
          }
          const matchProblem = matcherProblem(rule.match);
          if (matchProblem) problems.push(where + ".match: " + matchProblem);
          const url = rule.url;
          if (!(typeof url === "string" || typeof url === "function" || url instanceof URLImpl || isLegacyObject(url))) {
            problems.push(where + ".url: 文字列・URL・関数のどれかにしてください");
          }
        });
      }
    }

    if (config.options !== undefined) {
      if (!config.options || typeof config.options !== "object") {
        problems.push("options はオブジェクトにしてください");
      } else {
        Object.keys(config.options).forEach(function (key) {
          if (KNOWN_OPTIONS.indexOf(key) < 0) {
            warnings.push("options." + key + " は知らない項目なので無視します");
            return;
          }
          const value = config.options[key];
          if (key === "urlShorteners") {
            if (!(Array.isArray(value) && value.every(function (item) { return typeof item === "string"; }))) {
              problems.push("options.urlShorteners は文字列の配列にしてください");
            } else {
              warnings.push("options.urlShorteners は使いません（短縮 URL をたどるには外部と通信する必要があるため）");
            }
          } else if (typeof value !== "boolean") {
            problems.push("options." + key + " は true か false にしてください");
          } else if (key === "checkForUpdates" && value) {
            warnings.push("options.checkForUpdates は使いません（このアプリは外部と通信しません）");
          }
        });
      }
    }

    return { problems: problems, warnings: warnings };
  }

  // ---------------------------------------------------------------------------
  // finicky.* の便利関数
  // ---------------------------------------------------------------------------

  function matchHostnames(matchers) {
    const list = Array.isArray(matchers) ? matchers : [matchers];
    list.forEach(function (item) {
      if (!(item instanceof RegExp || typeof item === "string")) {
        throw new Error("matchHostnames に渡せるのは文字列か正規表現です（" + typeof item + " が渡されました）");
      }
    });
    return function (url) {
      const hostname = url.hostname;
      if (!hostname) {
        console.warn("ホスト名がありません:", url.href);
        return false;
      }
      return list.some(function (item) {
        if (item instanceof RegExp) {
          item.lastIndex = 0;
          return item.test(hostname);
        }
        return item === hostname;
      });
    };
  }

  global.finicky = {
    matchHostnames: matchHostnames,
    matchDomains: function (matchers) {
      console.warn("finicky.matchDomains は古い書き方です。finicky.matchHostnames を使ってください。");
      return matchHostnames(matchers);
    },
    getModifierKeys: function () {
      const keys = native.modifierKeys() || {};
      return {
        shift: Boolean(keys.shift),
        option: Boolean(keys.option),
        command: Boolean(keys.command),
        control: Boolean(keys.control),
        capsLock: Boolean(keys.capsLock),
        fn: Boolean(keys.fn),
      };
    },
    getSystemInfo: function () {
      const info = native.systemInfo() || {};
      return { localizedName: String(info.localizedName || ""), name: String(info.name || "") };
    },
    getPowerInfo: function () {
      const info = native.powerInfo() || {};
      const percentage = typeof info.percentage === "number" && info.percentage >= 0 ? info.percentage : null;
      return { isCharging: Boolean(info.isCharging), isConnected: Boolean(info.isConnected), percentage: percentage };
    },
    isAppRunning: function (name) {
      return Boolean(native.isAppRunning(String(name)));
    },
    getBattery: function () {
      console.error("finicky.getBattery は使えません。finicky.getPowerInfo を使ってください。");
      return { isCharging: false, isPluggedIn: false, chargePercentage: 0 };
    },
    notify: function () {
      console.error("finicky.notify は使えません。console.log などを使ってください。");
      return undefined;
    },
  };

  // ---------------------------------------------------------------------------
  // Swift から呼ぶ入口
  // ---------------------------------------------------------------------------

  let currentConfig = null;

  function errorMessage(error) {
    return error instanceof Error ? error.message : String(error);
  }

  function useConfig(exportsObject, moduleObject) {
    let config;
    if (exportsObject && exportsObject.default !== undefined) {
      config = exportsObject.default;
    } else if (moduleObject && moduleObject.exports && typeof moduleObject.exports === "object" && Object.keys(moduleObject.exports).length > 0) {
      console.warn("module.exports は古い書き方です。export default { ... } に書き換えるのをおすすめします。");
      config = moduleObject.exports;
    }
    const result = validateConfig(config);
    result.warnings.forEach(function (message) {
      console.warn(message);
    });
    if (result.problems.length === 0) currentConfig = config;
    return JSON.stringify({ problems: result.problems, warnings: result.warnings });
  }

  function options() {
    const values = (currentConfig && currentConfig.options) || {};
    return JSON.stringify({
      hideIcon: values.hideIcon === true,
      keepRunning: values.keepRunning !== false,
      logRequests: values.logRequests === true,
    });
  }

  function summary() {
    if (!currentConfig) return JSON.stringify({ handlers: 0, rewrites: 0, defaultBrowser: "" });
    let name = "";
    try {
      const browser = resolveBrowser(currentConfig.defaultBrowser, new FinickyURL("https://example.com", null), { opener: null });
      name = browser.appType === "none" ? "（開かない）" : browser.name + (browser.profile ? "（" + browser.profile + "）" : "");
    } catch (e) {
      name = "（関数で決める）";
    }
    return JSON.stringify({
      handlers: Array.isArray(currentConfig.handlers) ? currentConfig.handlers.length : 0,
      rewrites: Array.isArray(currentConfig.rewrite) ? currentConfig.rewrite.length : 0,
      defaultBrowser: name,
    });
  }

  function route(urlString, openerJSON) {
    if (!currentConfig) throw new Error("設定が読み込まれていません");
    const opener = openerJSON ? JSON.parse(openerJSON) : null;
    const options = { opener: opener };
    let url = new FinickyURL(urlString, opener);
    const rewrites = [];
    let handlerIndex = null;
    let error = null;
    let browser = null;

    try {
      if (Array.isArray(currentConfig.rewrite)) {
        currentConfig.rewrite.forEach(function (rule, index) {
          if (isMatch(rule.match, url, options)) {
            url = rewriteUrl(rule.url, url, options, 0);
            rewrites.push(index);
          }
        });
      }
      if (Array.isArray(currentConfig.handlers)) {
        for (let index = 0; index < currentConfig.handlers.length; index++) {
          const handler = currentConfig.handlers[index];
          if (isMatch(handler.match, url, options)) {
            handlerIndex = index;
            browser = resolveBrowser(handler.browser, url, options);
            break;
          }
        }
      }
    } catch (e) {
      error = errorMessage(e);
      handlerIndex = null;
      browser = null;
    }

    if (!browser) browser = resolveBrowser(currentConfig.defaultBrowser, url, options);

    return JSON.stringify({
      url: browser.url,
      browser: {
        name: browser.name,
        appType: browser.appType,
        openInBackground: browser.openInBackground,
        profile: browser.profile,
        args: browser.args,
      },
      error: error,
      handlerIndex: handlerIndex,
      rewrites: rewrites,
    });
  }

  // ---------------------------------------------------------------------------
  // TypeScript の型を外す（設定ファイルが .ts のとき）
  //
  // 型の部分を同じ長さの空白に置き換えるので、行と桁の位置は変わらない。
  // Finicky の設定で使う書き方（引数・戻り値・変数の型、import type、type / interface、
  // satisfies、as、!）に対応する。enum や namespace など、実行時の意味を持つ書き方には対応しない。
  // ---------------------------------------------------------------------------

  const PUNCTUATORS = [
    ">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=",
    "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=",
    "&=", "|=", "^=", "**", "<<", ">>",
  ];
  const REGEX_AFTER_WORDS = ["return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do", "else", "yield", "await"];
  const EXPRESSION_KEYWORDS = REGEX_AFTER_WORDS.concat(["if", "for", "while", "switch", "with", "catch", "function", "const", "let", "var", "import", "export", "class", "extends"]);

  function tsError(message, source, offset) {
    const line = source.slice(0, offset).split("\n").length;
    return new Error(line + " 行目: " + message);
  }

  function skipQuoted(source, index) {
    const quote = source[index];
    let i = index + 1;
    while (i < source.length) {
      const ch = source[i];
      if (ch === "\\") {
        i += 2;
        continue;
      }
      if (ch === quote) return i + 1;
      if (ch === "\n") break;
      i++;
    }
    throw tsError("文字列が閉じていません", source, index);
  }

  function skipTemplate(source, index) {
    let i = index + 1;
    while (i < source.length) {
      const ch = source[i];
      if (ch === "\\") {
        i += 2;
        continue;
      }
      if (ch === "`") return i + 1;
      if (ch === "$" && source[i + 1] === "{") {
        i += 2;
        let depth = 1;
        while (i < source.length && depth > 0) {
          const inner = source[i];
          if (inner === "'" || inner === '"') {
            i = skipQuoted(source, i);
            continue;
          }
          if (inner === "`") {
            i = skipTemplate(source, i);
            continue;
          }
          if (inner === "{") depth++;
          if (inner === "}") depth--;
          i++;
        }
        continue;
      }
      i++;
    }
    throw tsError("テンプレート文字列が閉じていません", source, index);
  }

  function tokenize(source) {
    const tokens = [];
    let i = 0;
    let last = null;
    const push = function (type, start, end) {
      const token = { type: type, value: source.slice(start, end), start: start, end: end };
      tokens.push(token);
      if (type !== "space" && type !== "comment") last = token;
    };
    while (i < source.length) {
      const ch = source[i];
      if (/\s/.test(ch)) {
        let j = i + 1;
        while (j < source.length && /\s/.test(source[j])) j++;
        push("space", i, j);
        i = j;
        continue;
      }
      if (ch === "/" && source[i + 1] === "/") {
        let j = source.indexOf("\n", i);
        if (j < 0) j = source.length;
        push("comment", i, j);
        i = j;
        continue;
      }
      if (ch === "/" && source[i + 1] === "*") {
        const close = source.indexOf("*/", i + 2);
        if (close < 0) throw tsError("コメントが閉じていません", source, i);
        push("comment", i, close + 2);
        i = close + 2;
        continue;
      }
      if (ch === "'" || ch === '"') {
        const j = skipQuoted(source, i);
        push("string", i, j);
        i = j;
        continue;
      }
      if (ch === "`") {
        const j = skipTemplate(source, i);
        push("template", i, j);
        i = j;
        continue;
      }
      if (ch === "/") {
        const regexAllowed =
          last === null ||
          (last.type === "punct" && [")", "]", "}"].indexOf(last.value) < 0) ||
          (last.type === "ident" && REGEX_AFTER_WORDS.indexOf(last.value) >= 0);
        if (regexAllowed) {
          let j = i + 1;
          let inClass = false;
          while (j < source.length) {
            const c = source[j];
            if (c === "\\") {
              j += 2;
              continue;
            }
            if (c === "\n") throw tsError("正規表現が閉じていません", source, i);
            if (c === "[") inClass = true;
            else if (c === "]") inClass = false;
            else if (c === "/" && !inClass) break;
            j++;
          }
          j++;
          while (j < source.length && /[a-z]/i.test(source[j])) j++;
          push("regex", i, j);
          i = j;
          continue;
        }
      }
      if (/[A-Za-z_$\u0080-\uFFFF]/.test(ch)) {
        let j = i + 1;
        while (j < source.length && /[A-Za-z0-9_$\u0080-\uFFFF]/.test(source[j])) j++;
        push("ident", i, j);
        i = j;
        continue;
      }
      if (/[0-9]/.test(ch) || (ch === "." && /[0-9]/.test(source[i + 1] || ""))) {
        let j = i + 1;
        while (j < source.length) {
          const c = source[j];
          if (/[0-9A-Za-z_.]/.test(c)) {
            j++;
          } else if ((c === "+" || c === "-") && /[eE]/.test(source[j - 1]) && !/^0[xX]/.test(source.slice(i, j))) {
            j++;
          } else {
            break;
          }
        }
        push("number", i, j);
        i = j;
        continue;
      }
      let matched = ch;
      for (const candidate of PUNCTUATORS) {
        if (source.startsWith(candidate, i)) {
          matched = candidate;
          break;
        }
      }
      if (matched === "?." && /[0-9]/.test(source[i + 2] || "")) matched = "?";
      push("punct", i, i + matched.length);
      i += matched.length;
    }
    return tokens;
  }

  function stripTypeScript(source) {
    const all = tokenize(source);
    const tokens = all.filter(function (token) {
      return token.type !== "space" && token.type !== "comment";
    });
    const count = tokens.length;
    const blanked = new Array(count).fill(false);
    const at = function (index) {
      return index >= 0 && index < count ? tokens[index] : null;
    };
    const value = function (index) {
      const token = at(index);
      return token ? token.value : "";
    };
    const isIdent = function (index, name) {
      const token = at(index);
      return Boolean(token && token.type === "ident" && (name === undefined || token.value === name));
    };
    const newlineBetween = function (a, b) {
      const first = at(a);
      const second = at(b);
      if (!first || !second) return true;
      return source.slice(first.end, second.start).indexOf("\n") >= 0;
    };
    const blank = function (from, to) {
      for (let k = from; k <= to && k < count; k++) blanked[k] = true;
    };

    // 対応するかっこ
    const closeOf = new Array(count).fill(-1);
    const stack = [];
    const pairs = { ")": "(", "]": "[", "}": "{" };
    for (let k = 0; k < count; k++) {
      const v = tokens[k].type === "punct" ? tokens[k].value : "";
      if (v === "(" || v === "[" || v === "{") {
        stack.push(k);
      } else if (v === ")" || v === "]" || v === "}") {
        const open = stack.pop();
        if (open === undefined || tokens[open].value !== pairs[v]) {
          throw tsError("かっこの対応が取れません", source, tokens[k].start);
        }
        closeOf[open] = k;
      }
    }
    if (stack.length > 0) throw tsError("かっこが閉じていません", source, tokens[stack[stack.length - 1]].start);

    const isExpressionEnd = function (index) {
      const token = at(index);
      if (!token) return false;
      if (token.type === "ident") return EXPRESSION_KEYWORDS.indexOf(token.value) < 0;
      if (token.type === "string" || token.type === "number" || token.type === "template" || token.type === "regex") return true;
      return token.type === "punct" && (token.value === ")" || token.value === "]" || token.value === "}");
    };

    const TYPE_PREFIX_WORDS = ["keyof", "typeof", "readonly", "unique", "infer", "new", "asserts", "is"];
    const isTypeEnd = function (index) {
      const token = at(index);
      if (!token) return false;
      if (token.type === "ident") return TYPE_PREFIX_WORDS.indexOf(token.value) < 0;
      if (token.type === "string" || token.type === "number" || token.type === "template") return true;
      return token.type === "punct" && [")", "]", "}", ">", ">>", ">>>"].indexOf(token.value) >= 0;
    };

    // start から始まる型の、最後のトークンの位置を返す（limit より手前で止まる）
    const scanType = function (start, limit) {
      let k = start;
      let angle = 0;
      let last = start - 1;
      let typeStartParen = false;
      while (k < count && k < limit) {
        const token = tokens[k];
        const v = token.type === "punct" ? token.value : null;
        if (angle === 0 && k > start) {
          const previousEndsType = isTypeEnd(last);
          if (previousEndsType) {
            const continues =
              v === "|" || v === "&" || v === "." || v === "[" || v === "<" || isIdent(k, "extends") || isIdent(k, "is") ||
              (v === "=>" && typeStartParen && value(last) === ")");
            if (!continues) break;
            if (v === "[" && closeOf[k] === k + 1) {
              last = k + 1;
              k += 2;
              continue;
            }
          }
        }
        if (v === "(" || v === "[" || v === "{") {
          typeStartParen = v === "(" && (k === start || ["|", "&", "=>", "<", ","].indexOf(value(k - 1)) >= 0 || isTypeEnd(k - 1) === false);
          const close = closeOf[k];
          last = close;
          k = close + 1;
          continue;
        }
        if (v === "<") angle++;
        else if (v === ">") angle--;
        else if (v === ">>") angle -= 2;
        else if (v === ">>>") angle -= 3;
        else if (angle === 0 && (v === "," || v === ";" || v === ")" || v === "]" || v === "}" || v === "=" || v === "?" || v === ":")) break;
        if (angle < 0) break;
        last = k;
        k++;
      }
      return last;
    };

    const isStatementStart = function (index) {
      if (index === 0) return true;
      const previous = value(index - 1);
      if (previous === ";" || previous === "{" || previous === "}") return true;
      return newlineBetween(index - 1, index) && isExpressionEnd(index - 1);
    };

    // 型の宣言の終わり（; まで、または型が終わった行の終わりまで）
    const declarationEnd = function (startOfType) {
      const end = scanType(startOfType, count);
      return value(end + 1) === ";" ? end + 1 : end;
    };

    for (let k = 0; k < count; k++) {
      if (blanked[k]) continue;
      const token = tokens[k];

      if (token.type === "ident") {
        // import type ... from "..."
        if (token.value === "import" && isIdent(k + 1, "type") && isStatementStart(k)) {
          let j = k + 2;
          while (j < count && !(isIdent(j, "from") && at(j + 1) && at(j + 1).type === "string")) j++;
          let end = j + 1;
          if (value(end + 1) === ";") end++;
          blank(k, end);
          continue;
        }
        // import { type A, b } の type A
        if (token.value === "type" && (value(k - 1) === "{" || value(k - 1) === ",") && isIdent(k + 1) && !isIdent(k + 1, "as")) {
          let end = k + 1;
          if (isIdent(end + 1, "as")) end += 2;
          if (value(end + 1) === ",") end++;
          blank(k, end);
          continue;
        }
        const exported = value(k - 1) === "export" && isStatementStart(k - 1);
        // type A = ...
        if (token.value === "type" && isIdent(k + 1) && (value(k + 2) === "=" || value(k + 2) === "<") && (exported || isStatementStart(k))) {
          let j = k + 2;
          if (value(j) === "<") {
            let angle = 0;
            for (; j < count; j++) {
              if (value(j) === "<") angle++;
              if (value(j) === ">") angle--;
              if (value(j) === ">>") angle -= 2;
              if (angle <= 0) break;
            }
            j++;
          }
          if (value(j) !== "=") throw tsError("type の書き方が読めません", source, token.start);
          blank(exported ? k - 1 : k, declarationEnd(j + 1));
          continue;
        }
        // export type { A }
        if (token.value === "type" && exported && value(k + 1) === "{") {
          let end = closeOf[k + 1];
          if (isIdent(end + 1, "from")) end += 2;
          if (value(end + 1) === ";") end++;
          blank(k - 1, end);
          continue;
        }
        // interface A { ... }
        if (token.value === "interface" && isIdent(k + 1) && (exported || isStatementStart(k))) {
          let j = k + 2;
          while (j < count && value(j) !== "{") j++;
          let end = closeOf[j];
          if (value(end + 1) === ";") end++;
          blank(exported ? k - 1 : k, end);
          continue;
        }
        // declare ...
        if (token.value === "declare" && isStatementStart(k) && isIdent(k + 1)) {
          let j = k + 1;
          while (j < count && value(j) !== ";" && !(value(j) === "{" )) j++;
          const end = value(j) === "{" ? closeOf[j] : j;
          blank(k, end);
          continue;
        }
        if ((token.value === "enum" || token.value === "namespace" || token.value === "module") && isIdent(k + 1) && isStatementStart(k)) {
          throw tsError(token.value + " には対応していません", source, token.start);
        }
        if (token.value === "abstract" && isIdent(k + 1, "class")) {
          throw tsError("abstract class には対応していません", source, token.start);
        }
        // x as T / x satisfies T
        if ((token.value === "as" || token.value === "satisfies") && (blanked[k - 1] || isExpressionEnd(k - 1)) && at(k + 1)) {
          const next = at(k + 1);
          const startsType =
            next.type === "ident" || next.type === "string" || next.type === "number" ||
            (next.type === "punct" && ["{", "[", "(", "<"].indexOf(next.value) >= 0);
          if (startsType) {
            blank(k, scanType(k + 1, count));
            continue;
          }
        }
        // const a: T = ... / let a!: T
        if ((token.value === "const" || token.value === "let" || token.value === "var") && at(k + 1)) {
          let j = k + 1;
          if (value(j) === "{" || value(j) === "[") {
            j = closeOf[j];
          }
          if (value(j + 1) === "!" && value(j + 2) === ":") {
            blank(j + 1, j + 1);
            j++;
          }
          if (value(j + 1) === ":") {
            blank(j + 1, scanType(j + 2, count));
          }
          continue;
        }
      }

      // f<T>(...) / new Map<K, V>() の型引数
      if (token.type === "punct" && token.value === "<" && isIdent(k - 1) && isExpressionEnd(k - 1)) {
        let angle = 0;
        let j = k;
        let ok = true;
        for (; j < count; j++) {
          const t = tokens[j];
          const v = t.type === "punct" ? t.value : null;
          if (v === "<") angle++;
          else if (v === ">") angle--;
          else if (v === ">>") angle -= 2;
          else if (v === ">>>") angle -= 3;
          else if (v === "(" || v === "[" || v === "{") {
            j = closeOf[j];
            continue;
          } else if (v !== null && [",", ".", "|", "&", ":", ";", "?", "=>"].indexOf(v) < 0) {
            ok = false;
            break;
          } else if (t.type === "regex" || t.type === "template") {
            ok = false;
            break;
          }
          if (angle <= 0) break;
        }
        if (ok && angle === 0 && value(j + 1) === "(") {
          blank(k, j);
          k = j;
          continue;
        }
      }

      if (token.type === "punct" && token.value === "!" && isExpressionEnd(k - 1) && !newlineBetween(k - 1, k)) {
        // 非 null の印 x!
        const next = value(k + 1);
        if (next !== "=" && next !== "==") {
          blank(k, k);
          continue;
        }
      }

      if (token.type === "punct" && token.value === "(") {
        const close = closeOf[k];
        let isParams = false;
        let returnTypeEnd = -1;
        const previous = at(k - 1);
        const previousWord = previous && previous.type === "ident" ? previous.value : null;

        if (value(close + 1) === "=>") {
          isParams = true;
        } else if (value(close + 1) === ":") {
          const end = scanType(close + 2, count);
          const after = value(end + 1);
          if (after === "=>") {
            isParams = true;
            returnTypeEnd = end;
          } else if (after === "{" && previousWord && ["if", "for", "while", "switch", "with", "catch"].indexOf(previousWord) < 0) {
            isParams = true;
            returnTypeEnd = end;
          }
        } else if (value(close + 1) === "{" && previousWord && ["if", "for", "while", "switch", "with"].indexOf(previousWord) < 0) {
          isParams = true;
        }
        if (previousWord === "function" || (isIdent(k - 2, "function") && previousWord)) {
          isParams = true;
        }

        if (isParams) {
          let inDefault = false;
          let j = k + 1;
          // function f(this: Window, ...) の this
          if (isIdent(j, "this") && value(j + 1) === ":") {
            let end = scanType(j + 2, close);
            if (value(end + 1) === ",") end++;
            blank(j, end);
            j = end + 1;
          }
          while (j < close) {
            const v = value(j);
            if (blanked[j]) {
              j++;
              continue;
            }
            if (v === "(" || v === "[" || v === "{") {
              j = closeOf[j] + 1;
              continue;
            }
            if (v === ",") {
              inDefault = false;
            } else if (v === "=") {
              inDefault = true;
            } else if (!inDefault && v === "?" && value(j + 1) === ":") {
              blank(j, j);
            } else if (!inDefault && v === ":") {
              const end = scanType(j + 1, close);
              blank(j, end);
              j = end + 1;
              continue;
            }
            j++;
          }
          if (returnTypeEnd >= 0) blank(close + 1, returnTypeEnd);
        }
      }
    }

    // 型の部分を空白にする（改行は残す）
    let output = "";
    let cursor = 0;
    for (let k = 0; k < count; k++) {
      if (!blanked[k]) continue;
      let from = tokens[k].start;
      let to = tokens[k].end;
      // 続けて消すトークンのあいだの空白やコメントもまとめて消す
      while (k + 1 < count && blanked[k + 1]) {
        k++;
        to = tokens[k].end;
      }
      output += source.slice(cursor, from) + source.slice(from, to).replace(/[^\n]/g, " ");
      cursor = to;
    }
    output += source.slice(cursor);
    return output;
  }

  function keepNewlines(text) {
    return text.replace(/[^\n]/g, "");
  }

  // ES モジュールの書き方（import / export）を、JavaScriptCore でそのまま動く形に直す。
  // 行番号がずれないよう、消した部分の改行は残す。
  function prepareSource(text, isTypeScript) {
    let source = String(text).replace(/^\uFEFF/, "").replace(/^#![^\n]*/, "");
    if (isTypeScript) source = stripTypeScript(source);
    // 型のためだけの import（import type ... や finicky.d.ts の読み込み）は消してよい
    source = source.replace(/^[ \t]*import\s+type\s+[\w$*\s,{}]+?\s+from\s*["'][^"'\n]*["'][ \t]*;?/gm, keepNewlines);
    source = source.replace(/^[ \t]*import\s+[\w$*\s,{}]+?\s+from\s*["'][^"'\n]*\.d\.ts["'][ \t]*;?/gm, keepNewlines);
    if (/^[ \t]*import[\s{*]/m.test(source)) {
      throw new Error("設定ファイルから別のファイルを読み込む import には対応していません");
    }
    source = source.replace(/(^|[;}])([ \t]*)export\s+default\s+/gm, "$1$2__finickyExports.default = ");
    source = source.replace(/^([ \t]*)export\s+(?=(?:const|let|var|function|class|async)\b)/gm, "$1");
    if (/^[ \t]*export\s*\{/m.test(source)) {
      throw new Error("export { ... } の書き方には対応していません。export default { ... } で書いてください");
    }
    return (
      "(function (module, exports, __finickyExports) {" +
      source +
      "\n})(__module, __module.exports, __finickyExports);"
    );
  }

  global.__router = {
    prepareSource: prepareSource,
    useConfig: useConfig,
    options: options,
    summary: summary,
    route: route,
    // テスト用
    stripTypeScript: stripTypeScript,
    matchWildcard: matchWildcard,
    autodetectAppType: autodetectAppType,
  };
})(globalThis);
"""##
}
