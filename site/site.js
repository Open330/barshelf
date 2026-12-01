(() => {
  const root = document.documentElement;
  const title = document.querySelector("title");
  const englishTitle = title.textContent;
  const syncSectionLink = lang => {
    const section = location.hash.match(/^#([a-z0-9-]+)-(en|ko)$/);
    if (!section || section[2] === lang) return;
    const id = `${section[1]}-${lang}`;
    const heading = document.getElementById(id);
    if (heading) {
      history.replaceState(history.state, "", `#${id}`);
      heading.scrollIntoView();
    }
  };
  const setLanguage = lang => {
    root.lang = root.dataset.lang = lang;
    title.textContent = lang === "ko" ? title.dataset.ko : englishTitle;
    syncSectionLink(lang);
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
    const saved = savedLanguage();
    if (event.persisted && saved && root.lang !== saved) setLanguage(saved);
  });

  const addCopyButtons = () => {
    for (const code of document.querySelectorAll(".guide-body pre, pre[data-copy-code]")) {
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
    syncSectionLink(root.lang);
    const button = document.querySelector("[data-language-toggle]");
    button.hidden = false;
    button.addEventListener("click", () => {
      const lang = root.lang === "ko" ? "en" : "ko";
      setLanguage(lang);
      try { localStorage.setItem("barshelf-lang", lang); } catch {}
    });
    addCopyButtons();
    try {
      const query = sessionStorage.getItem("barshelf-gallery-query") || "";
      for (const link of document.querySelectorAll("[data-gallery-back]")) link.search = query;
    } catch {}

  });
})();
