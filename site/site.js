(() => {
  const root = document.documentElement;
  const title = document.querySelector("title");
  const englishTitle = title.textContent;
  const visitGuideSection = ({focus = false} = {}) => {
    const hash = location.hash.slice(1);
    if (!hash) return;
    const sections = document.querySelectorAll(`.guide-body[data-copy="${root.lang}"] [data-guide-section]`);
    for (const heading of sections) {
      const section = heading.dataset.guideSection;
      if (![section, `${section}-en`, `${section}-ko`].includes(hash)) continue;
      if (hash !== section) history.replaceState(history.state, "", `#${section}`);
      if (focus) heading.focus({preventScroll: true});
      heading.scrollIntoView();
      break;
    }
  };
  const setLanguage = lang => {
    root.lang = root.dataset.lang = lang;
    title.textContent = lang === "ko" ? title.dataset.ko : englishTitle;
    document.dispatchEvent(new Event("barshelf-language-change"));
  };
  const savedLanguage = () => {
    try {
      const saved = localStorage.getItem("barshelf-lang");
      if (saved === "ko" || saved === "en") return saved;
    } catch {}
  };
  const browserLanguage = /^ko(?:-|$)/i.test(navigator.language) ? "ko" : "en";
  setLanguage(savedLanguage() || browserLanguage);
  window.addEventListener("pageshow", event => {
    if (!event.persisted) {
      requestAnimationFrame(() => visitGuideSection({focus: true}));
      return;
    }
    const saved = savedLanguage();
    if (saved && root.lang !== saved) {
      setLanguage(saved);
      visitGuideSection();
    }
  });

  const addCopyButtons = () => {
    for (const code of document.querySelectorAll(".guide-body pre, [data-widget-guide] pre, pre[data-copy-code]")) {
      const controls = document.createElement("div");
      controls.className = "code-copy";
      const button = document.createElement("button");
      button.type = "button";
      const feedback = document.createElement("span");
      feedback.setAttribute("role", "status");
      const setCopyLanguage = () => {
        let heading = code.previousElementSibling;
        while (heading && (!heading.matches("h2, h3") || getComputedStyle(heading).display === "none")) {
          heading = heading.previousElementSibling;
        }
        button.textContent = root.lang === "ko" ? "코드 복사" : "Copy code";
        const localizedHeading = heading?.querySelector(`[data-copy="${root.lang}"]`);
        const context = localizedHeading?.textContent || heading?.textContent || code.textContent.trim().split("\n", 1)[0];
        button.setAttribute("aria-label", `${button.textContent} · ${context}`);
        feedback.textContent = "";
      };
      setCopyLanguage();
      document.addEventListener("barshelf-language-change", setCopyLanguage);
      button.addEventListener("click", async () => {
        try {
          await navigator.clipboard.writeText(code.textContent);
          feedback.textContent = root.lang === "ko" ? "복사했습니다." : "Copied.";
          return;
        } catch {}
        const selection = window.getSelection();
        if (selection) {
          code.tabIndex = -1;
          code.focus();
          const range = document.createRange();
          range.selectNodeContents(code);
          selection.removeAllRanges();
          selection.addRange(range);
          feedback.textContent = root.lang === "ko"
            ? "코드를 선택했습니다. Command-C 또는 Ctrl+C로 복사하세요."
            : "Code selected. Press Command-C or Ctrl+C to copy.";
        }
      });
      controls.append(button, feedback);
      code.before(controls);
    }
  };

  document.addEventListener("DOMContentLoaded", () => {
    const button = document.querySelector("[data-language-toggle]");
    button.hidden = false;
    button.addEventListener("click", event => {
      const lang = root.lang === "ko" ? "en" : "ko";
      setLanguage(lang);
      visitGuideSection({focus: event.detail === 0});
      try { localStorage.setItem("barshelf-lang", lang); } catch {}
    });
    addCopyButtons();
    window.addEventListener("hashchange", () => visitGuideSection({focus: true}));
    const params = new URLSearchParams(location.search);
    const galleryQuery = new URLSearchParams();
    for (const key of ["q", "category"]) {
      const value = params.get(key);
      if (value) galleryQuery.set(key, value);
    }
    for (const link of document.querySelectorAll("[data-gallery-back]")) {
      if (link.hash) link.search = galleryQuery.toString();
    }

  });
})();
