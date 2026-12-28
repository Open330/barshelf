#!/usr/bin/env python3
"""Generates the landing site's widget catalog and setup guides.

    python3 scripts/build-widget-pages.py <site-dir>

Writes `<site-dir>/widgets/index.html` (every registry entry),
`<site-dir>/widgets/<slug>/index.html` for each widget with enough to say, and
`<site-dir>/guides/` and `<site-dir>/sitemap.xml`. The Pages workflow runs it
after staging `site/`.

Every widget has an installation page. The sitemap includes pages with an
edited guide or enough material and a preview. The other installation pages
remain reachable from the catalog and opt out of search indexing.

The registry, widget manifests and previews supply the catalog. Korean copy
also comes from the native gallery's strings.
"""
from __future__ import annotations

import html
import json
import pathlib
import re
import shutil
import sys
import zipfile
from urllib.parse import quote

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITE_URL = "https://barshelf.jiun.dev"
REPO_URL = "https://github.com/Open330/barshelf"
RELEASED_VERSION = (ROOT / "RELEASED_VERSION").read_text(encoding="utf-8").strip()
RELEASE_ASSETS_URL = f"{REPO_URL}/releases/download/v{RELEASED_VERSION}"
APP_DOWNLOAD_URL = f"{RELEASE_ASSETS_URL}/BarShelf-{RELEASED_VERSION}-arm64.zip"
PACKAGE_URL = "https://raw.githubusercontent.com/Open330/barshelf/main/registry/packages"
PACKAGE_REVISIONS = {"v0.7.45": "8b32913a9c179751e4864ed5699bd82548b8ca01"}
PREVIEWS = ROOT / "assets" / "widget-previews"
GUIDES = ROOT / "docs" / "guides"
DETAILS = GUIDES / "widget-details"
GALLERY_TEXT = ROOT / "Sources" / "MenubucketApp" / "Gallery" / "GalleryEntryText.swift"
STRINGS = json.loads((ROOT / "Localization" / "Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
OTPEEK_PACKAGE_REVISION = "30e609d8ca438677f15cbe21867b8d30e892a3f5"

MIN_README_WORDS = 80
MIN_DESCRIPTION_WORDS = 30

# Preview files named before the widget ids settled.
PREVIEW_ALIASES = {"aas-usage": "aas", "otpeek": "otp", "recent-files-grid": "files"}

# Search-facing titles for widgets whose names are not what people type.
TITLES = {
    "aas-usage": "Claude Code and Codex usage in the macOS menu bar",
    "otpeek": "OTP codes in the macOS menu bar",
    "developer-inbox": "GitHub review requests and notifications in the macOS menu bar",
    "sensors": "Mac temperatures, fans and power in the menu bar",
    "system": "CPU, memory and disk in the macOS menu bar",
    "mac-alerts": "Low disk space, CPU and temperature alerts for Mac",
    "tend-watch": "Watch coding agents from the macOS menu bar",
    "codex-reset": "Will Codex reset? A quota reset forecast in the macOS menu bar",
    "github-status": "GitHub status in the macOS menu bar",
    "network": "Network speed and local IP in the macOS menu bar",
    "exchange": "USD to KRW exchange rate in the macOS menu bar",
    "stock": "Stock prices in the macOS menu bar",
    "battery-meter": "Battery percentage in the macOS menu bar",
    "keep-awake": "Keep your Mac awake for a few hours from the menu bar",
    "now-playing": "Now playing from Music or Spotify in the macOS menu bar",
    "weather": "Weather in the macOS menu bar",
}

# Widgets that live in another repository have no README here. Say what the
# companion tool is, in words taken from that tool's own README.
INTROS = {
    "aas-usage": (
        "[aas](https://github.com/Open330/aas) lets you use several Claude Code, Codex and other "
        "coding-agent accounts side by side. This widget runs `aas usage --json` and displays the usage "
        "meters and reset times that the CLI returns for each account."
    ),
    "otpeek": (
        "[OTPeek](https://github.com/jiunbae/otpeek) is a cross-platform OTP authenticator with a "
        "shared Rust core and a CLI. This widget shows the codes in your OTPeek vault with a countdown, "
        "so a 2FA code is one click away in the menu bar."
    ),
    "tend-watch": (
        "[tend](https://github.com/Open330/tend) watches the Claude Code, Codex and Gemini CLI sessions "
        "you already run in tmux and tells you which one needs you. This widget puts that list in the "
        "BarShelf popover, one row per agent."
    ),
}

# Registry categories as visitors should read them. "Demo" is a gallery shelf
# name; docs/widgets/README.md calls the same widgets "Everyday".
CATEGORY_LABELS = {"Demo": "Everyday"}


def category_of(widget: dict) -> str:
    category = widget.get("category") or "Other"
    return CATEGORY_LABELS.get(category, category)


KIND_LABELS = {
    "exec": ("Command (exec)", "명령 (exec)"),
    "workflow": ("Workflow (no code)", "워크플로 (코드 없음)"),
    "script": ("TypeScript script", "TypeScript 스크립트"),
}

EXTERNAL_NAMES_KO = {
    "dev.menubucket.stashbar-recent-files": "Stashbar 최근 파일",
    "dev.barshelf.aas-usage": "aas 사용량",
    "dev.barshelf.aas-alerts": "aas 알림",
    "dev.barshelf.tend-watch": "tend 모니터",
    "dev.barshelf.otpeek": "OTP 코드",
}

REQUIRES_KO = {
    "Deno runtime": "Deno 런타임",
    "Tailscale app or tailscale CLI": "Tailscale 앱 또는 tailscale CLI",
}

PERMISSION_LABELS = {
    "exec": ("Run commands", "명령 실행"),
    "env": ("Environment variables", "환경 변수"),
    "keychain": ("Keychain", "키체인"),
    "network": ("Network", "네트워크"),
    "notifications": ("Notifications", "알림"),
    "quitApps": ("Quit apps", "앱 종료"),
    "readPaths": ("Read files", "파일 읽기"),
    "reminders": ("Reminders", "미리 알림"),
    "calendar": ("Calendars", "캘린더"),
    "system": ("Read system data", "시스템 정보 읽기"),
    "storage": ("Widget storage", "위젯 상태 저장"),
    "vault": ("Vault access", "보관함 액세스"),
}

RELATED_GUIDES = {
    "today": ("focus-session",),
    "focus-timer": ("focus-session",),
    "recent-files-grid": ("work-with-files",),
    "github-status": ("development-shelf",),
    "project-status": ("development-shelf",),
    "developer-inbox": ("development-shelf", "build-a-widget"),
}

GUIDE_LABELS = {
    "focus-session": ("Follow a 25-minute session", "25분 집중 세션 따라 하기"),
    "work-with-files": ("Follow the file workflow", "파일 작업 가이드"),
    "development-shelf": ("Set up a development shelf", "개발용 선반 구성하기"),
    "build-a-widget": ("Build a widget", "위젯 만들기"),
}

AUTOMATION_APPS = {
    "now-playing": ("Music or Spotify", "음악 또는 Spotify"),
    "reminders": ("Reminders", "미리 알림"),
    "next-meeting": ("Calendar", "캘린더"),
}

def korean(key: str, fallback: str | None = None) -> str:
    entry = STRINGS.get(key, {}).get("localizations", {}).get("ko", {})
    return entry.get("stringUnit", {}).get("value", key if fallback is None else fallback)


def category_ko(category: str) -> str:
    return "기타" if category == "Other" else korean(category)


def localized_html(en: str, ko: str) -> str:
    if en == ko:
        return en
    return f'<span data-copy="en" lang="en">{en}</span><span data-copy="ko" lang="ko">{ko}</span>'


def localized(en: str, ko: str | None = None) -> str:
    return localized_html(html.escape(en), html.escape(korean(en) if ko is None else ko))


def gallery_summaries(widgets: list[dict]) -> dict[str, tuple[str, str]]:
    # Native GalleryEntryText pairs each widget ID with its catalog key. Read
    # just this literal switch so a summary edit updates both galleries.
    summary = GALLERY_TEXT.read_text(encoding="utf-8").partition("static func summary(forID")[2]
    switch = summary.partition("\n    }")[0]
    cases = re.findall(r'case "([^"]+)":', switch)
    pairs = re.findall(r'case "([^"]+)":\s*return String\(localized: "([^"]+)"\)', switch)
    if not cases or cases != [widget_id for widget_id, _ in pairs]:
        raise ValueError("Expected literal widget IDs and string catalog keys in GalleryEntryText.summary")
    summaries = {}
    for widget_id, key in pairs:
        translated = korean(key, "")
        if not translated:
            raise ValueError(f"Missing Korean gallery summary for {widget_id}")
        summaries[widget_id] = key, translated
    result = {}
    corrected = {"dev.barshelf.downloads-new", "dev.barshelf.aas-usage"}
    for widget in widgets:
        widget_id = widget["id"]
        en, ko = summaries.get(widget_id, ("", ""))
        result[widget_id] = (en if widget_id in corrected else widget["description"], ko)
    return result


def slug_of(widget: dict) -> str:
    return widget["id"].rsplit(".", 1)[-1]


def preview_of(slug: str) -> pathlib.Path | None:
    path = PREVIEWS / f"tile-{PREVIEW_ALIASES.get(slug, slug)}.png"
    return path if path.exists() else None


def packaged_release(widget: dict) -> str | None:
    install = widget.get("install", {})
    if not (bundled := install.get("bundled")):
        return None
    match = re.fullmatch(
        rf"{re.escape(PACKAGE_URL)}/(v[0-9]+\.[0-9]+\.[0-9]+)/{re.escape(bundled)}\.mbw",
        install.get("archiveURL", ""),
    )
    return match[1] if match else None


def widget_files(widget: dict) -> tuple[dict, str]:
    if release := packaged_release(widget):
        bundled = widget["install"]["bundled"]
        with zipfile.ZipFile(ROOT / "registry" / "packages" / release / f"{bundled}.mbw") as archive:
            manifest = json.loads(archive.read("widget.json"))
            readme = archive.read("README.md").decode("utf-8") if "README.md" in archive.namelist() else ""
            return manifest, readme
    directory = ROOT / "widgets" / slug_of(widget)
    manifest = directory / "widget.json"
    readme = directory / "README.md"
    return (json.loads(manifest.read_text()) if manifest.exists() else {},
            readme.read_text() if readme.exists() else "")


def name_ko(widget: dict, manifest: dict) -> str:
    name = widget["name"]
    if manifest.get("id") == widget["id"]:
        return manifest.get("localizations", {}).get("ko", {}).get(name, name)
    return EXTERNAL_NAMES_KO.get(widget["id"], name)


def index_widget_page(widget: dict, readme: str) -> bool:
    slug = slug_of(widget)
    if all((DETAILS / f"{slug}.{lang}.md").is_file() for lang in ("en", "ko")):
        return True
    if preview_of(slug) is None:
        return False
    return (len(readme.split()) >= MIN_README_WORDS
            or len(widget["description"].split()) >= MIN_DESCRIPTION_WORDS)


def widget_source(widget: dict) -> str:
    install = widget.get("install", {})
    if release := packaged_release(widget):
        bundled = install["bundled"]
        if bundled == "bitwarden":
            return f"{REPO_URL}/blob/{release}/widgets/{bundled}/widget.json"
        return f"{REPO_URL}/tree/{release}/widgets/{bundled}"
    return widget.get("webManifest") or widget.get("readme") or install.get("url") or widget.get("homepage", REPO_URL)


# --- Markdown ----------------------------------------------------------------
# Widget READMEs use a small subset: headings, paragraphs, lists, tables,
# fenced code, inline code, links, bold and italics. Anything else renders as
# plain text.

def inline(text: str, base: str) -> str:
    parts = re.split(r"(`[^`]+`)", text)
    out = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) > 1:
            out.append(f"<code>{html.escape(part[1:-1])}</code>")
            continue
        part = html.escape(part, quote=False)
        part = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", part)
        part = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", part)

        def link(m: re.Match) -> str:
            href = html.unescape(m.group(2))
            if not re.match(r"^[a-z]+:|^[/#]", href):
                href = f"{base}/{href}"
            return f'<a href="{html.escape(href)}" rel="noopener">{m.group(1)}</a>'

        out.append(re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, part))
    return "".join(out)


def markdown(source: str, base: str, *, heading_language: str = "en") -> str:
    lines = source.splitlines()
    out: list[str] = []
    para: list[str] = []
    items: list[str] = []
    list_tag = ""
    i = 0

    def flush() -> None:
        nonlocal list_tag
        if para:
            out.append(f"<p>{inline(' '.join(para), base)}</p>")
            para.clear()
        if items:
            out.append(f"<{list_tag}>" + "".join(f"<li>{inline(t, base)}</li>" for t in items) + f"</{list_tag}>")
            items.clear()
            list_tag = ""

    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if stripped.startswith("```"):
            flush()
            code = []
            i += 1
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i])
                i += 1
            out.append(f"<pre><code>{html.escape(chr(10).join(code))}</code></pre>")
        elif stripped.startswith("|"):
            flush()
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if not all(re.fullmatch(r":?-+:?", c) for c in cells):
                    rows.append(cells)
                i += 1
            i -= 1
            head, *rest = rows
            out.append("<table><thead><tr>" + "".join(f"<th>{inline(c, base)}</th>" for c in head)
                       + "</tr></thead><tbody>"
                       + "".join("<tr>" + "".join(f"<td>{inline(c, base)}</td>" for c in r) + "</tr>" for r in rest)
                       + "</tbody></table>")
        elif m := re.match(r"^(#{1,6})\s+(.*?)(?: \{#([a-z0-9-]+)\})?$", stripped):
            flush()
            level = len(m.group(1))
            if level > 1:  # the page renders its own h1
                tag = "h2" if level == 2 else "h3"
                anchor = ""
                if section := m.group(3):
                    id_suffix = "-ko" if heading_language == "ko" else ""
                    anchor = f' id="{section}{id_suffix}" data-guide-section="{section}" tabindex="-1"'
                out.append(f"<{tag}{anchor}>{inline(m.group(2), base)}</{tag}>")
        elif m := re.match(r"^([-*]|\d+\.)\s+(.*)", stripped):
            if para:
                flush()
            tag = "ol" if m.group(1)[0].isdigit() else "ul"
            if items and tag != list_tag:
                flush()
            list_tag = tag
            items.append(m.group(2))
        elif not stripped:
            flush()
        elif items and line.startswith((" ", "\t")):
            items[-1] += " " + stripped
        elif stripped.startswith(("![", "<")):
            flush()  # images and raw HTML have no place in the page body
        else:
            if items:
                flush()
            para.append(stripped)
        i += 1
    flush()
    return "\n".join(out)


# --- Pages -------------------------------------------------------------------

CSS = """
:root{--ink:#111315;--muted:#676d72;--paper:#f5f3ef;--panel:#fff;--line:rgba(17,19,21,.12);
--accent:#d85f4b;--max:1040px;--font:-apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;
--mono:ui-monospace,"SF Mono",Menlo,Consolas,monospace;color-scheme:light}
*{box-sizing:border-box}
html{scroll-padding-top:76px}
[hidden],html[data-lang="en"] [data-copy="ko"],html[data-lang="ko"] [data-copy="en"]{display:none!important}
[data-copy="ko"]{word-break:keep-all;overflow-wrap:anywhere}
body{margin:0;background:var(--paper);color:var(--ink);font-family:var(--font);line-height:1.6;-webkit-font-smoothing:antialiased}
a{color:inherit}
img{display:block;max-width:100%;height:auto}
:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
.wrap{width:min(var(--max),calc(100% - 32px));margin:0 auto}
.nav{position:sticky;top:0;z-index:5;background:rgba(245,243,239,.92);backdrop-filter:blur(12px);border-bottom:1px solid var(--line)}
.nav-inner{display:flex;align-items:center;gap:18px;min-height:60px}
.skip-link{position:fixed;top:8px;left:16px;z-index:6;padding:8px 14px;background:var(--panel);border-radius:8px;transform:translateY(-200%)}
.skip-link:focus{transform:none}
.brand{display:flex;align-items:center;gap:10px;font-weight:700;text-decoration:none}
.brand img{width:28px;height:28px;border-radius:7px}
.nav a.link{display:inline-flex;align-items:center;min-height:44px;color:var(--ink);text-decoration:none;font-size:15px}
.language{min-height:44px;padding:0 8px;border:0;background:none;color:var(--ink);font:inherit;cursor:pointer}
.spacer{flex:1}
.btn{display:inline-flex;align-items:center;min-height:44px;padding:0 18px;border-radius:10px;font-weight:600;text-decoration:none;border:1px solid transparent}
.btn.dark{background:var(--ink);color:#fff}
.btn.line{border-color:rgba(17,19,21,.22)}
.crumbs{margin:28px 0 0;font-size:14px;color:var(--muted)}
.crumbs a{text-decoration:none}
h1{font-size:clamp(34px,5vw,52px);line-height:1.05;margin:14px 0 12px;letter-spacing:0}
h2{font-size:24px;margin:40px 0 10px}
h3{font-size:18px;margin:28px 0 8px}
.lead{font-size:clamp(17px,2vw,20px);color:#2c3033;max-width:720px;margin:0}
.head{display:grid;grid-template-columns:1.1fr .9fr;gap:40px;align-items:start;padding-bottom:12px}
.head.no-preview{grid-template-columns:1fr}
.shot{background:var(--panel);border:1px solid var(--line);border-radius:18px;padding:18px}
.facts{display:grid;grid-template-columns:max-content 1fr;gap:8px 18px;margin:24px 0 0;font-size:15px}
.facts dt{color:var(--muted)}
.facts dd{margin:0;overflow-wrap:anywhere}
.head>*{min-width:0}
.actions{display:flex;flex-wrap:wrap;gap:12px;margin-top:26px}
.body{max-width:760px;overflow-wrap:anywhere}
code{font-family:var(--mono);font-size:.92em;background:rgba(17,19,21,.06);padding:1px 5px;border-radius:5px}
pre{background:#111315;color:#f1efe9;padding:16px 18px;border-radius:12px;white-space:pre-wrap;overflow-wrap:anywhere}
pre code{background:none;padding:0;color:inherit}
.code-copy button{min-height:32px;padding:4px 8px;background:var(--panel);color:var(--ink);border:1px solid #73777b;border-radius:6px;font:inherit;cursor:pointer}
.code-copy [role="status"]{margin-inline-start:8px;font-size:14px}
.code-copy + pre{margin-top:8px}
.body table{border-collapse:collapse;width:100%;font-size:15px;margin:14px 0;display:block;overflow-x:auto}
.body th,.body td{border-bottom:1px solid var(--line);padding:8px 10px;text-align:left;vertical-align:top}
.body th{color:var(--muted);font-weight:600}
.filters{display:flex;flex-wrap:wrap;gap:12px 16px;margin:28px 0 8px}
.filters label{display:grid;gap:4px;font-weight:600;min-width:0}
.filters label:first-child{flex:1 1 260px;max-width:420px}
.filters input,.filters select{width:100%;min-width:0;min-height:44px;padding:8px 12px;
border:1px solid #73777b;border-radius:8px;background:var(--panel);color:var(--ink);font:inherit;font-weight:400}
.result-count{margin:8px 0 0;color:var(--muted)}
.empty-actions{display:flex;flex-wrap:wrap;gap:8px;margin:12px 0 24px}
.empty-actions button{cursor:pointer;background:var(--panel);color:var(--ink);font:inherit;font-weight:600}
.install-note{margin:12px 0 0;color:var(--muted);font-size:15px}
.grid{columns:3 280px;column-gap:16px;margin:18px 0 8px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:16px;padding:18px;display:flex;flex-direction:column;gap:10px;scroll-margin-top:80px;break-inside:avoid;margin:0 0 16px}
.card h3{margin:0;font-size:18px}
.card p{margin:0;color:#2c3033;font-size:15px}
.card .more{margin-top:auto;font-weight:600;font-size:14px;scroll-margin:8px}
.card img{width:100%;border-radius:10px;border:1px solid var(--line)}
.card-facts summary{cursor:pointer;font-weight:600;font-size:14px;line-height:32px}
.card-facts .facts{grid-template-columns:1fr;gap:2px;margin:8px 0 0;font-size:14px}
.card-facts dt:not(:first-child){margin-top:5px}
.card-facts dd{overflow-wrap:anywhere}
.guide-grid{list-style:none;padding:0;display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,280px),1fr));gap:16px;margin:24px 0}
.guide-grid .card{margin:0}
.guide-grid h2{margin:0;font-size:20px;line-height:1.3}
.guide-grid h2 a{text-underline-offset:.16em}
.guide-body{margin-top:28px}
.guide-body li+li{margin-top:8px}
.guide-body a{text-underline-offset:.16em}
.guide-next{margin-top:36px;border-top:1px solid var(--line);padding-top:18px;display:flex;flex-wrap:wrap;gap:12px 24px}
footer{margin-top:72px;border-top:1px solid var(--line);padding:28px 0 40px;color:var(--muted);font-size:14px}
footer .wrap{display:flex;flex-wrap:wrap;gap:18px;align-items:center}
footer a{text-decoration:none}
@media (max-width:820px){.head{grid-template-columns:1fr}.nav a.link:not(.guide-link){display:none}}
@media (max-width:420px){
  .nav-inner{gap:8px}.nav .btn{padding-inline:10px}
  .facts{grid-template-columns:1fr;gap:3px}.facts dt:not(:first-child){margin-top:6px}
}
@media (max-width:374px){.nav .btn{display:none}}
"""

FILTER_JS = r"""
(() => {
  const filters = document.querySelector(".filters");
  const search = filters.querySelector('input[type="search"]');
  const category = filters.querySelector("select");
  const status = document.querySelector(".result-count");
  const recovery = document.querySelector(".empty-actions");
  const clearSearch = recovery.querySelector("[data-clear-search]");
  const clearCategory = recovery.querySelector("[data-clear-category]");
  const categories = new Set([...category.options].map(option => option.value));
  const normalize = text => text.normalize("NFKC").toLowerCase().replace(/\p{Pd}/gu, " ");
  const sections = [...document.querySelectorAll("[data-category]")].map(section => ({
    section,
    cards: [...section.querySelectorAll(".card")].map(card => {
      const terms = normalize(card.dataset.search);
      return {card, detail: card.querySelector(".more"), terms, compact: terms.replace(/\s+/g, "")};
    }),
  }));
  const cards = sections.flatMap(section => section.cards);
  const anchoredCard = () => cards.find(({card}) => "#" + card.id === location.hash);
  const searchTokens = () => normalize(search.value).trim().split(/\s+/).filter(Boolean);
  const matchesSearch = ({terms, compact}, tokens) => tokens.every(token => terms.includes(token) ||
    (/[가-힣]/.test(token) && compact.includes(token)));
  const syncDetailLinks = params => {
    const query = new URLSearchParams();
    if (search.value.trim()) query.set("q", params.get("q"));
    if (category.value) query.set("category", category.value);
    const queryString = query.toString();
    for (const {detail} of cards) detail.search = queryString;
  };
  const updateResults = () => {
    const tokens = searchTokens();
    let count = 0;
    for (const {section, cards} of sections) {
      const inCategory = !category.value || category.value === section.dataset.category;
      let sectionCount = 0;
      for (const entry of cards) {
        const {card} = entry;
        card.hidden = !inCategory || !matchesSearch(entry, tokens);
        if (!card.hidden) sectionCount++;
      }
      section.hidden = sectionCount === 0;
      count += sectionCount;
    }
    const ko = document.documentElement.lang === "ko";
    const scope = [search.value.trim(), category.value && category.selectedOptions[0].textContent].filter(Boolean);
    const context = scope.join(" · ");
    const matches = count
      ? (ko ? `위젯 ${cards.length}개 중 ${count}개` : `${count} of ${cards.length} widgets`)
      : (ko ? "일치하는 위젯 없음" : "No matching widgets");
    const message = context ? `${matches} · ${context}` : matches;
    if (status.textContent !== message) status.textContent = message;
    recovery.hidden = count > 0 || !scope.length;
    clearSearch.hidden = !search.value.trim();
    clearCategory.hidden = !category.value;
  };
  const localizeFilters = () => {
    const lang = document.documentElement.lang;
    for (const option of category.options) option.textContent = option.dataset[lang];
    updateResults();
  };
  const restoreFilters = () => {
    const url = new URL(location.href);
    const params = url.searchParams;
    const selected = params.get("category");
    search.value = params.get("q") ?? "";
    category.value = categories.has(selected) ? selected : "";
    const target = anchoredCard();
    if (target) {
      // A shared card link can contain filters that would hide its target.
      if (!matchesSearch(target, searchTokens())) {
        search.value = "";
        params.delete("q");
      }
      if (category.value && category.value !== target.card.closest("[data-category]").dataset.category) {
        category.value = "";
        params.delete("category");
      }
      if (url.href !== location.href) history.replaceState(history.state, "", url);
    }
    syncDetailLinks(params);
    updateResults();
  };
  const restoreCardFocus = () => {
    const target = anchoredCard();
    if (!target || target.card.hidden) return;
    target.card.scrollIntoView();
    target.detail.focus({preventScroll: true});
    target.detail.scrollIntoView({block: "nearest", inline: "nearest"});
  };
  const saveFilters = method => {
    const url = new URL(location.href);
    for (const [key, value] of [["q", search.value.trim()], ["category", category.value]]) {
      if (value) url.searchParams.set(key, value);
      else url.searchParams.delete(key);
    }
    updateResults();
    if (anchoredCard()?.card.hidden) url.hash = "";
    if (url.href !== location.href) history[method](history.state, "", url);
    syncDetailLinks(url.searchParams);
  };
  search.addEventListener("input", () => saveFilters("replaceState"));
  category.addEventListener("change", () => saveFilters("pushState"));
  clearSearch.addEventListener("click", () => {
    search.value = "";
    saveFilters("replaceState");
    search.focus();
  });
  clearCategory.addEventListener("click", () => {
    category.value = "";
    saveFilters("pushState");
    category.focus();
  });
  document.addEventListener("barshelf-language-change", localizeFilters);
  const restoreGalleryLocation = () => {
    restoreFilters();
    requestAnimationFrame(restoreCardFocus);
  };
  window.addEventListener("popstate", restoreGalleryLocation);
  window.addEventListener("pageshow", restoreGalleryLocation);
  restoreFilters();
  filters.hidden = false;
  localizeFilters();
})();
"""

def plain(text: str) -> str:
    return re.sub(r"[`*]", "", text).strip()


def summary(text: str, limit: int = 160) -> str:
    text = plain(text)
    if len(text) <= limit:
        return text
    cut = text[:limit].rsplit(" ", 1)[0].rstrip(",;:—- ")
    return cut + "…"


def document(*, title: str, title_ko: str, description: str, path: str, image: str,
             body: str, breadcrumbs: list[tuple[str, str]], script: str = "",
             index: bool = True) -> str:
    url = f"{SITE_URL}{path}"
    widget_slug = path.removeprefix("/widgets/").strip("/") if path.startswith("/widgets/") else ""
    gallery_path = f"/widgets/#{widget_slug}" if widget_slug else "/widgets/"
    crumbs_ld = json.dumps({
        "@context": "https://schema.org",
        "@type": "BreadcrumbList",
        "itemListElement": [
            {"@type": "ListItem", "position": n, "name": name, "item": f"{SITE_URL}{href}"}
            for n, (name, href) in enumerate(breadcrumbs, 1)
        ],
    }, ensure_ascii=False)
    e = html.escape
    robots = "" if index else '<meta name="robots" content="noindex,follow" />'
    return f"""<!doctype html>
<html lang="en" data-lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title data-ko="{e(title_ko)}">{e(title)}</title>
  <script src="/site.js"></script>
  <meta name="description" content="{e(description)}" />
  {robots}
  <link rel="canonical" href="{url}" />
  <meta property="og:type" content="website" />
  <meta property="og:title" content="{e(title)}" />
  <meta property="og:description" content="{e(description)}" />
  <meta property="og:url" content="{url}" />
  <meta property="og:image" content="{image}" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content="{e(title)}" />
  <meta name="twitter:description" content="{e(description)}" />
  <meta name="twitter:image" content="{image}" />
  <meta name="theme-color" content="#111315" />
  <link rel="icon" href="/icon-512.png" />
  <script type="application/ld+json">{crumbs_ld}</script>
  <style>{CSS}</style>
</head>
<body>
  <a class="skip-link" href="#main-content">{localized("Skip to content", "본문으로 건너뛰기")}</a>
  <header class="nav">
    <nav class="wrap nav-inner">
      <a class="brand" href="/"><img src="/icon-512.png" alt="" />BarShelf</a>
      <a class="link" href="{gallery_path}" data-gallery-back>{localized("Widgets")}</a>
      <a class="link guide-link" href="/guides/">{localized("Guides", "가이드")}</a>
      <a class="link" href="/guides/build-a-widget/">{localized("Build a widget", "위젯 만들기")}</a>
      <span class="spacer"></span>
      <button class="language" type="button" data-language-toggle hidden><span data-copy="en" lang="ko">한국어</span><span data-copy="ko" lang="en">English</span></button>
      <a class="btn dark" href="{APP_DOWNLOAD_URL}" rel="noopener" data-download>{localized("Download")}</a>
    </nav>
  </header>
  <main class="wrap" id="main-content" tabindex="-1">
{body}
  </main>
  <footer>
    <div class="wrap">
      <a class="brand" href="/"><img src="/icon-512.png" alt="" />BarShelf</a>
      <a href="{gallery_path}" data-gallery-back>{localized("Widgets")}</a>
      <a href="/guides/">{localized("Guides", "가이드")}</a>
      <a href="{REPO_URL}" rel="noopener">GitHub</a>
      <a href="/guides/start-here/" rel="noopener">{localized("Docs", "문서")}</a>
      <a href="{REPO_URL}/blob/main/docs/PRIVACY.md" rel="noopener">{localized("Privacy")}</a>
      <span class="spacer"></span>
      <span>MIT © Jiun Bae</span>
    </div>
  </footer>
  {f"<script>{script}</script>" if script else ""}
</body>
</html>
"""


def permissions_of(perms: dict) -> str:
    parts = []
    for key, value in perms.items():
        label = localized(*PERMISSION_LABELS.get(key, (key, key)))
        if value is True or (key in {"storage", "vault"} and isinstance(value, dict)):
            parts.append(label)
        elif isinstance(value, list) and value:
            values = [v["command"] if isinstance(v, dict) else str(v) for v in value]
            parts.append(f"{label} " + ", ".join(f"<code>{html.escape(v)}</code>" for v in dict.fromkeys(values)))
    return " · ".join(parts) if parts else localized("None")


def bundled_archive(widget: dict, manifest: dict) -> str | None:
    version = widget.get("version")
    release = packaged_release(widget)
    if (release and version and manifest.get("id") == widget["id"]
            and manifest.get("version") == version):
        url = widget["install"]["archiveURL"]
        revision = PACKAGE_REVISIONS.get(release)
        return url.replace("/main/registry/packages/", f"/{revision}/registry/packages/", 1) if revision else url
    return None


def install_facts(widget: dict, manifest: dict, archive_url: str | None) -> list[tuple[str, str]]:
    listed = localized("See the publisher’s setup", "제작자 설치 안내 확인")
    requirements = widget.get("requires")
    metadata = manifest if archive_url else widget
    permissions = metadata.get("permissions")
    version = metadata.get("version")
    minimum = metadata.get("minHostVersion")
    permission_label = localized("Permissions") if archive_url else localized("Registry permissions", "목록에 공개된 권한")
    source = widget.get("webManifest")
    if archive_url:
        release = packaged_release(widget)
        bundled = widget["install"]["bundled"]
        source = f"{REPO_URL}/blob/{release}/widgets/{bundled}/widget.json"
    if source:
        label = localized("Permissions from pinned manifest", "고정 매니페스트에 선언된 권한")
        permission_label = f'<a href="{html.escape(source)}" rel="noopener">{label}</a>'
    facts = [
        (localized("Requires", "필요한 도구"),
         localized(requirements, REQUIRES_KO.get(requirements)) if requirements else
         localized("Nothing beyond BarShelf", "BarShelf만 필요") if archive_url else listed),
        (localized("Widget version", "위젯 버전"),
         html.escape(version) if version else localized("See the publisher’s release", "제작자 릴리스 확인")),
        (localized("Minimum BarShelf", "최소 BarShelf 버전"),
         html.escape(minimum) if minimum else localized("No minimum listed", "최소 버전 표기 없음")),
        (permission_label,
         permissions_of(permissions or {}) if archive_url or permissions is not None else listed),
    ]
    # Reminders 0.4 and Next Meeting 0.3 read through macOS's own access, not Automation.
    if (apps := AUTOMATION_APPS.get(slug_of(widget))) and not any(
            (permissions or {}).get(key) for key in ("reminders", "calendar")):
        facts.append((localized("macOS Automation", "macOS 자동화"), localized(*apps)))
    return facts


def fact_rows(facts: list[tuple[str, str]]) -> str:
    return "".join(f"<dt>{label}</dt><dd>{value}</dd>" for label, value in facts)


def install_block(widget: dict, archive_url: str | None) -> str:
    install = widget.get("install", {})
    url = install.get("url", "")
    heading = f'<h2>{localized("Install")}</h2>'
    brew = "<pre><code>brew install --cask open330/tap/barshelf</code></pre>"
    cli_guide = f'<a href="/guides/cli/">{localized("Get the separate BarShelf CLI", "별도 BarShelf CLI 설치하기")}</a>'
    package_hint = localized(
        "Run this command from the folder with the downloaded package. If the CLI is outside your PATH, use the full path to the extracted barshelf binary.",
        "내려받은 패키지가 있는 폴더에서 아래 명령을 실행하세요. PATH에 CLI가 없다면 압축을 푼 barshelf 실행 파일의 전체 경로를 사용하세요.",
    )
    if install.get("bundled"):
        instructions = localized(
            "Open the BarShelf icon in the menu bar, then choose ⋯ → Add Widget… and find the widget in the Gallery. "
            "Review any access requests when you first run it.",
            "메뉴 막대의 BarShelf 아이콘을 누른 뒤 ⋯ → 위젯 추가…를 선택하고 갤러리에서 위젯을 찾으세요. 처음 실행할 때 권한 요청이 나타나면 범위를 확인하세요.",
        )
        gallery_fallback = f"{heading}\n<p>{instructions}</p>\n{brew}\n"
        if not archive_url:
            return gallery_fallback

        package_label = localized("Download the widget package", "위젯 패키지 다운로드")
        app_label = localized("Download BarShelf for Mac", "Mac용 BarShelf 다운로드")
        filename = html.escape(pathlib.PurePosixPath(archive_url).name)
        return (
            f"{heading}\n<p>{instructions}</p>\n"
            f'<details><summary>{localized("Manual package installation", "패키지 수동 설치")}</summary>'
            f'<p><a href="{html.escape(archive_url)}">{package_label}</a> · {cli_guide}</p>'
            f'<p>{package_hint}</p><pre data-copy-code><code>barshelf install ./{filename}</code></pre></details>\n'
            f'<p><a href="{APP_DOWNLOAD_URL}" data-download>{app_label}</a></p>\n'
            f"{brew}"
        )
    deep_link = html.escape(f"barshelf://install?url={quote(url, safe='')}")
    instructions = localized_html(
        f'<a href="{deep_link}">Open the installer in BarShelf</a> and review the installation prompt. You can also use the optional CLI.',
        f'<a href="{deep_link}">BarShelf에서 설치 화면을 열고</a> 설치 내용을 확인하세요. 별도 CLI로도 설치할 수 있습니다.',
    )
    prerequisite = ""
    source_note = ""
    if gallery_url := widget.get("appGalleryURL"):
        gallery_source = localized("App Gallery source on the publisher’s main branch", "앱 갤러리 출처 (제작자의 main 브랜치)")
        web_source = localized("Manifest from this pinned web package", "웹에서 설치하는 고정 패키지의 매니페스트")
        source_note = (f'<p><a href="{html.escape(widget["webManifest"])}">{web_source}</a> · '
                       f'<a href="{html.escape(gallery_url)}">{gallery_source}</a></p>')
    manual = f"<pre data-copy-code><code>barshelf install {html.escape(url)}</code></pre>"
    if url.endswith(".mbw"):
        filename = html.escape(pathlib.PurePosixPath(url).name)
        download = localized("Download the pinned widget package", "고정 위젯 패키지 다운로드")
        manual = (f'<p><a href="{html.escape(url)}">{download}</a></p><p>{package_hint}</p>'
                  f'<pre data-copy-code><code>barshelf install ./{filename}</code></pre>')
    if slug_of(widget) == "aas-usage":
        prerequisite = (
            f'<p>{localized("Install aas first.", "먼저 aas를 설치하세요.")}</p>\n'
            '<pre><code>brew install open330/tap/aas</code></pre>\n'
        )
    return (
        f"{heading}\n{prerequisite}<p>{instructions} {cli_guide}</p>\n{source_note}\n"
        f"{manual}\n"
        f"<p>{localized('Don’t have BarShelf yet?', 'BarShelf가 아직 설치되어 있지 않나요?')}</p>\n"
        f"{brew}"
    )


def widget_page(widget: dict, manifest: dict, readme: str, descriptions: tuple[str, str], *,
                has_preview: bool, index: bool) -> str:
    slug = slug_of(widget)
    name = widget["name"]
    ko_name = name_ko(widget, manifest)
    label = localized(name, ko_name)
    e = html.escape
    kind = manifest.get("entry", {}).get("kind") or widget.get("kind", "")
    category = category_of(widget)
    source = widget_source(widget)
    archive_url = bundled_archive(widget, manifest)
    facts = [
        (localized("Category"), localized(category, category_ko(category))),
        (localized("Type"), localized(*KIND_LABELS.get(kind, (kind or "—", kind or "—")))),
        *install_facts(widget, manifest, archive_url),
    ]
    if (manifest.get("statusItem") or {}).get("mode") not in (None, "none"):
        facts.append((localized("Menu Bar"), localized("Can show its reading in the menu bar", "메뉴 막대에 값을 표시할 수 있습니다.")))
    if interval := (manifest.get("refresh") or {}).get("interval"):
        number, unit, unit_ko = (interval // 60, "min", "분") if interval % 60 == 0 else (interval, "s", "초")
        facts.append((localized("Refresh"), localized(f"Configured interval {number} {unit}", f"설정된 간격 {number}{unit_ko}")))
    primary_url, primary_label = "#install", localized("Install", "설치 방법")
    install_note = ""
    packaged_url = archive_url or widget.get("install", {}).get("url", "")
    if packaged_url.endswith(".mbw"):
        primary_url = e(f"barshelf://install?url={quote(packaged_url, safe='')}")
        primary_label = localized("Open in BarShelf", "BarShelf에서 열기")
        handoff = localized(
            "On a Mac with BarShelf installed, confirm the installation in the app.",
            "BarShelf가 설치된 Mac에서 열고 앱에서 설치를 확인하세요.",
        )
        guide = localized("Other ways to install", "다른 설치 방법")
        install_note = f'<p class="install-note">{handoff} <a href="#install">{guide}</a></p>'
    if slug == "weather":
        weather_setup = localized(
            "Set the place name, latitude and longitude, then allow access to Open-Meteo.",
            "장소 이름, 위도, 경도를 설정하고 Open-Meteo 연결을 허용하세요.",
        )
        install_note += f'<p class="install-note">{weather_setup}</p>'
    elif slug == "otpeek":
        privacy_note = localized(
            "Service icons are on by default and can send an inferred service domain to Google. Turn off Show service icons in widget settings to use codes without icon lookups.",
            "서비스 아이콘은 기본으로 켜져 있으며 추정한 서비스 도메인을 Google에 보낼 수 있습니다. 위젯 설정에서 Show service icons를 끄면 아이콘 조회 없이 코드를 확인할 수 있습니다.",
        )
        install_note += f'<p class="install-note">{privacy_note}</p>'
    ref = packaged_release(widget) or "main"
    readme_base = f"{REPO_URL}/blob/{ref}/widgets/{slug}"
    # An external widget's intro reads better than its terse registry line, so
    # it leads and the registry line moves into the body.
    description, description_ko = descriptions
    lead, body_md = description, readme
    if not body_md and slug in INTROS:
        lead = INTROS[slug]
        body_md = description
    lead_en_html = inline(lead, readme_base)
    lead_html = localized_html(lead_en_html, e(description_ko) if description_ko else lead_en_html)
    en_path = DETAILS / f"{slug}.en.md"
    ko_path = DETAILS / f"{slug}.ko.md"
    en_notes = markdown(en_path.read_text(encoding="utf-8"), REPO_URL) if en_path.is_file() else markdown(body_md, readme_base)
    if ko_path.is_file():
        ko_notes = markdown(ko_path.read_text(encoding="utf-8"), REPO_URL)
        notes = (f'<div data-widget-guide data-copy="en" lang="en">{en_notes}</div>'
                 f'<div data-widget-guide data-copy="ko" lang="ko">{ko_notes}</div>')
    else:
        notes = (f'<h2 data-copy="ko" lang="ko">제작자 참고 문서 (영어)</h2><div lang="en">{en_notes}</div>'
                 if en_notes else "")
    related_links = "".join(f'<a href="/guides/{guide}/">{localized(*GUIDE_LABELS[guide])}</a>'
                            for guide in RELATED_GUIDES.get(slug, ()))
    related = f'<p class="guide-next">{related_links}</p>' if related_links else ""
    picture = '<div class="shot"><img src="preview.png" alt="" /></div>' if has_preview else ""
    head_class = "head" if has_preview else "head no-preview"
    headline = TITLES.get(slug)
    title = f"{headline} — {name} · BarShelf" if headline else f"{name} widget for the macOS menu bar · BarShelf"
    body = f"""    <p class="crumbs"><a href="/">BarShelf</a> › <a href="/widgets/#{slug}" data-gallery-back>{localized("Widgets")}</a> › {label}</p>
    <section class="{head_class}">
      <div>
        <h1>{label}</h1>
        <p class="lead">{lead_html}</p>
        <div class="actions">
          <a class="btn dark" href="{primary_url}">{primary_label}</a>
          <a class="btn line" href="{e(source)}" rel="noopener">{localized("View source", "소스 보기")}</a>
        </div>
        {install_note}
        <dl class="facts">{fact_rows(facts)}</dl>
      </div>
      {picture}
    </section>
    <section class="body">
      <div id="install">
{install_block(widget, archive_url)}
        <p><a href="/guides/start-here/">{localized("Set up BarShelf", "BarShelf 설치하고 시작하기")}</a> · <a href="/guides/permissions-and-troubleshooting/">{localized("Permissions and troubleshooting", "권한과 문제 해결")}</a></p>
      </div>
{notes}
{related}
    </section>"""
    return document(
        title=title,
        title_ko=f"{ko_name} · BarShelf macOS 메뉴 막대 위젯",
        description=summary(description),
        path=f"/widgets/{slug}/",
        image=f"{SITE_URL}/widgets/{slug}/preview.png" if has_preview else f"{SITE_URL}/shots/og-image.jpg",
        body=body,
        index=index,
        breadcrumbs=[("BarShelf", "/"), ("Widgets", "/widgets/"), (name, f"/widgets/{slug}/")],
    )


def index_page(widgets: list[dict], previews: set[str],
               manifests: dict[str, dict], summaries: dict[str, tuple[str, str]]) -> str:
    e = html.escape
    aliases = {
        widget_id: re.findall(r'"([^"]+)"', terms)
        for widget_id, terms in re.findall(
            r'"([^"]+)": Official\([^\n]*?keywords: \[([^\]]*)\]', GALLERY_TEXT.read_text(encoding="utf-8")
        )
    }
    groups: dict[str, list[dict]] = {}
    for w in widgets:
        groups.setdefault(category_of(w), []).append(w)
    options = ['<option value="" data-en="All categories" data-ko="모든 카테고리">All categories</option>']
    sections = []
    for category in sorted(groups):
        ko_category = category_ko(category)
        options.append(f'<option value="{e(category)}" data-en="{e(category)}" data-ko="{e(ko_category)}">{e(category)}</option>')
        cards = []
        for w in sorted(groups[category], key=lambda w: w["name"].lower()):
            slug = slug_of(w)
            name = w["name"]
            manifest = manifests[slug]
            ko_name = name_ko(w, manifest)
            description, ko_description = summaries[w["id"]]
            description_html = inline(description, REPO_URL)
            requirements = w.get("requires") or ""
            ko_requirements = REQUIRES_KO.get(requirements, requirements)
            automation = ("macOS Automation 자동화 " + " ".join(AUTOMATION_APPS[slug])
                          if slug in AUTOMATION_APPS and not any(
                              w.get("permissions", {}).get(key) for key in ("reminders", "calendar")) else "")
            search = e(" ".join((name, ko_name, description, ko_description, slug, category, ko_category,
                                 requirements, ko_requirements, automation, "widget widgets 위젯",
                                 *aliases.get(w["id"], ()), *w.get("tags", ()))))
            thumb = ""
            if slug in previews and (preview := preview_of(slug)):
                # Reserve the thumbnail's space using the PNG IHDR dimensions.
                with preview.open("rb") as image:
                    header = image.read(24)
                width = int.from_bytes(header[16:20], "big")
                height = int.from_bytes(header[20:24], "big")
                thumb = f'<img src="{slug}/preview.png" width="{width}" height="{height}" alt="" loading="lazy" />'
            action = localized("Details", "자세히 보기")
            link = (f'<a class="more" href="{slug}/" aria-labelledby="{slug}-action {slug}-name">'
                    f'<span id="{slug}-action">{action}</span> <span aria-hidden="true">→</span></a>')
            facts = install_facts(w, manifest, bundled_archive(w, manifest))
            facts_label = localized("Compatibility and permissions", "호환성과 권한")
            disclosure = (
                f'<details class="card-facts"><summary aria-labelledby="{slug}-facts {slug}-name">'
                f'<span id="{slug}-facts">{facts_label}</span></summary>'
                f'<dl class="facts">{fact_rows(facts)}</dl></details>'
            )
            cards.append(
                f'<article class="card" id="{slug}" data-search="{search}">{thumb}'
                f'<h3 id="{slug}-name">{localized(name, ko_name)}</h3>'
                f'<p>{localized_html(description_html, e(ko_description) if ko_description else description_html)}</p>'
                f'{disclosure}{link}</article>'
            )
        sections.append(
            f'    <section data-category="{e(category)}">\n'
            f'      <h2>{localized(category, ko_category)}</h2>\n'
            f'      <div class="grid">{chr(10).join(cards)}</div>\n'
            '    </section>'
        )
    lead = localized(
        f"{len(widgets)} native macOS menu bar widgets, from Claude Code and Codex usage to OTP codes, "
        "GitHub reviews and Mac sensors. Each one runs behind the same BarShelf icon, and any command-line tool can "
        "become one more.",
        f"Claude Code와 Codex 사용량, OTP 코드, GitHub 리뷰, Mac 센서 등을 보여 주는 macOS 메뉴 막대 위젯 "
        f"{len(widgets)}개를 BarShelf 아이콘 하나에서 열 수 있습니다. 명령줄 도구로 위젯을 더 만들 수도 있습니다.",
    )
    body = f"""    <p class="crumbs"><a href="/">BarShelf</a> › {localized("Widgets")}</p>
    <h1>{localized("BarShelf widgets", "BarShelf 위젯")}</h1>
    <p class="lead">{lead}</p>
    <div class="actions">
      <a class="btn dark" href="{APP_DOWNLOAD_URL}" rel="noopener" data-download>{localized("Download BarShelf", "BarShelf 다운로드")}</a>
      <a class="btn line" href="/guides/">{localized("Read setup guides", "설정 가이드 보기")}</a>
      <a class="btn line" href="/guides/build-a-widget/">{localized("Build your own", "위젯 만들기")}</a>
    </div>
    <div class="filters" role="search" hidden>
      <label><span>{localized("Search widgets")}</span><input type="search" autocomplete="off" /></label>
      <label><span>{localized("Category")}</span><select autocomplete="off">{''.join(options)}</select></label>
    </div>
    <p class="result-count" role="status" aria-atomic="true"></p>
    <div class="empty-actions" hidden>
      <button class="btn line" type="button" data-clear-search>{localized("Clear search", "검색 지우기")}</button>
      <button class="btn line" type="button" data-clear-category>{localized("Show all categories", "모든 카테고리 보기")}</button>
    </div>
{chr(10).join(sections)}"""
    return document(
        title="macOS menu bar widgets — BarShelf widget gallery",
        title_ko="macOS 메뉴 막대 위젯 · BarShelf 위젯 갤러리",
        description=summary(f"{len(widgets)} native macOS menu bar widgets for BarShelf: Claude Code and Codex "
                            "usage, OTP codes, GitHub reviews, Mac sensors, calendar, weather and more."),
        path="/widgets/",
        image=f"{SITE_URL}/shots/og-image.jpg",
        body=body,
        breadcrumbs=[("BarShelf", "/"), ("Widgets", "/widgets/")],
        script=FILTER_JS,
    )


def build_guides(out: pathlib.Path) -> list[str]:
    label = ("Guides", "가이드")
    image = f"{SITE_URL}/shots/og-image.jpg"
    section = [("BarShelf", "/"), (label[0], "/guides/")]
    directory = out / "guides"
    directory.mkdir(exist_ok=True)
    paths, cards = ["/guides/"], []
    crumbs = f'<a href="/">BarShelf</a> › <a href="/guides/">{localized(*label)}</a>'

    def read(path: pathlib.Path) -> tuple[str, str, str]:
        header, lead, body = path.read_text(encoding="utf-8").strip().split("\n\n", 2)
        if not header.startswith("# ") or not lead or not body:
            raise ValueError(f"Expected a title, introduction, and body in {path}")
        return header[2:], lead, body

    for source in sorted(GUIDES.glob("*.en.md")):
        slug = source.name.removesuffix(".en.md").partition("-")[2]
        path = f"/guides/{slug}/"
        title, lead, body = read(source)
        title_ko, lead_ko, body_ko = read(source.with_name(source.name.replace(".en.md", ".ko.md")))
        paths.append(path)
        headline = localized(title, title_ko)
        intro = localized(lead, lead_ko)
        cards.append(f'<li class="card"><h2><a href="{path}">{headline}</a></h2><p>{intro}</p></li>')
        guide = f"""    <p class="crumbs">{crumbs} › {headline}</p>
    <h1>{headline}</h1>
    <p class="lead">{intro}</p>
    <div class="body guide-body" data-copy="en" lang="en">{markdown(body, REPO_URL)}</div>
    <div class="body guide-body" data-copy="ko" lang="ko">{markdown(body_ko, REPO_URL, heading_language="ko")}</div>
    <div class="guide-next">
      <a href="/guides/">{localized("All guides", "모든 가이드")}</a>
      <a href="/widgets/">{localized("Browse widgets", "위젯 둘러보기")}</a>
    </div>"""
        page = directory / slug
        page.mkdir(exist_ok=True)
        (page / "index.html").write_text(document(
            title=f"{title} · BarShelf", title_ko=f"{title_ko} · BarShelf",
            description=summary(lead), path=path, image=image,
            body=guide, breadcrumbs=section + [(title, path)],
        ), encoding="utf-8")

    lead = ("Follow a setup from the first install to a shelf for your day, your files, "
            "or your development work. Each guide shows what to add, what access it needs, and what to check if it fails.")
    hub = f"""    <p class="crumbs"><a href="/">BarShelf</a> › {localized(*label)}</p>
    <h1>{localized("BarShelf guides", "BarShelf 가이드")}</h1>
    <p class="lead">{localized(lead, "처음 설치부터 하루 일정, 작업 파일, 개발에 맞춘 선반 구성까지 따라 해 보세요. 가이드마다 추가할 위젯, 필요한 권한, 문제가 생겼을 때 확인할 항목을 안내합니다.")}</p>
    <div class="actions"><a class="btn line" href="/widgets/">{localized("Browse widgets", "위젯 둘러보기")}</a></div>
    <ul class="guide-grid">{''.join(cards)}</ul>"""
    (directory / "index.html").write_text(document(
        title="BarShelf guides", title_ko="BarShelf 가이드",
        description=summary(lead), path=paths[0], image=image, body=hub, breadcrumbs=section,
    ), encoding="utf-8")
    return paths


def sitemap(paths: list[str]) -> str:
    urls = "".join(f"  <url>\n    <loc>{SITE_URL}{p}</loc>\n  </url>\n" for p in paths)
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + urls + "</urlset>\n")


def web_entry(widget: dict) -> dict:
    identity = widget["id"], widget.get("version")
    if identity == ("dev.barshelf.aas-usage", "0.4.0"):
        return {
            **widget,
            "webManifest": "https://github.com/Open330/aas/blob/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/widget.json",
            "permissions": {**(widget.get("permissions") or {}), "env": ["AAS_BIN"]},
        }
    if identity != ("dev.barshelf.otpeek", "0.1.0"):
        return widget
    # Package the repository's OTP manifest fixture so the web installer
    # only needs one small archive, even when GitHub's Contents API is limited.
    path = "registry/packages/external/otpeek-0.1.0.mbw"
    with zipfile.ZipFile(ROOT / path) as package:
        manifest = json.loads(package.read("widget.json"))
    if (manifest["id"], manifest["version"]) != (widget["id"], widget["version"]):
        raise ValueError("The pinned OTP package does not match the catalog entry")
    return {
        **widget,
        "install": {"url": f"https://raw.githubusercontent.com/Open330/barshelf/{OTPEEK_PACKAGE_REVISION}/{path}"},
        "webManifest": f"{REPO_URL}/blob/{OTPEEK_PACKAGE_REVISION}/Tests/fixtures/otpeek.widget.json",
        "appGalleryURL": widget["install"]["url"],
        "permissions": manifest.get("permissions", {}),
        "minHostVersion": manifest.get("minHostVersion"),
    }


def build(out: pathlib.Path) -> list[str]:
    homepage = out / "index.html"
    if homepage.is_file():
        # Keep the standalone HTML's release-page fallback. The built site's
        # buttons point directly to the recorded signed release, like Gallery.
        home = homepage.read_text(encoding="utf-8")
        for attr, url in (("data-download", APP_DOWNLOAD_URL), ("data-checksums", f"{RELEASE_ASSETS_URL}/SHA256SUMS")):
            release_link = rf'href="{re.escape(REPO_URL)}/releases/(?:latest|download/[^"]+)"(?=[^>]*\b{attr}\b)'
            home = re.sub(release_link, f'href="{url}"', home)
        homepage.write_text(home, encoding="utf-8")
    registry = json.loads((ROOT / "registry" / "index.json").read_text())
    widgets = [web_entry(w) for w in registry.get("widgets", registry)]
    files = {slug_of(w): widget_files(w) for w in widgets}
    indexed = {slug_of(w) for w in widgets if index_widget_page(w, files[slug_of(w)][1])}
    previews = {slug for slug in indexed if preview_of(slug) is not None}
    manifests = {slug: manifest for slug, (manifest, _) in files.items()}
    summaries = gallery_summaries(widgets)
    out_widgets = out / "widgets"
    if out_widgets.exists():
        shutil.rmtree(out_widgets)
    out_widgets.mkdir(parents=True)
    for w in widgets:
        slug = slug_of(w)
        page_dir = out_widgets / slug
        page_dir.mkdir()
        if slug in previews:
            shutil.copyfile(preview_of(slug), page_dir / "preview.png")
        (page_dir / "index.html").write_text(
            widget_page(w, *files[slug], summaries[w["id"]],
                        has_preview=slug in previews, index=slug in indexed),
            encoding="utf-8",
        )
    (out_widgets / "index.html").write_text(index_page(widgets, previews, manifests, summaries), encoding="utf-8")
    paths = ["/", "/widgets/"] + [f"/widgets/{slug_of(w)}/" for w in widgets if slug_of(w) in indexed]
    paths += build_guides(out)
    (out / "sitemap.xml").write_text(sitemap(paths), encoding="utf-8")
    return paths


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    paths = build(pathlib.Path(sys.argv[1]))
    print(f"ok: sitemap with {len(paths)} URLs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
