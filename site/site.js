(() => {
  const root = document.documentElement;
  const title = document.querySelector("title");
  const englishTitle = title.textContent;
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
    const saved = savedLanguage();
    if (event.persisted && saved && root.lang !== saved) setLanguage(saved);
  });

  const addCopyButtons = () => {
    if (!navigator.clipboard?.writeText) return;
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
        const context = heading?.textContent || code.textContent.trim().split("\n", 1)[0];
        button.setAttribute("aria-label", `${button.textContent} · ${context}`);
        feedback.textContent = "";
      };
      setCopyLanguage();
      document.addEventListener("barshelf-language-change", setCopyLanguage);
      button.addEventListener("click", async () => {
        let copied = false;
        try {
          await navigator.clipboard.writeText(code.textContent);
          copied = true;
        } catch {}
        feedback.textContent = copied
          ? (root.lang === "ko" ? "복사했습니다." : "Copied.")
          : (root.lang === "ko" ? "코드를 선택해 복사하세요." : "Select the code to copy it.");
      });
      controls.append(button, feedback);
      code.before(controls);
    }
  };

  document.addEventListener("DOMContentLoaded", () => {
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

    const links = document.querySelectorAll("a[data-download]");
    if (!links.length) return;
    // The release page remains available if the asset lookup fails.
    fetch("https://api.github.com/repos/Open330/barshelf/releases/latest")
      .then(response => response.ok ? response.json() : null)
      .then(release => {
        const zip = release?.assets?.find(asset => /^BarShelf-[0-9.]+-arm64\.zip$/.test(asset.name));
        const url = zip?.browser_download_url;
        if (url?.startsWith("https://github.com/Open330/barshelf/releases/download/")) {
          for (const link of links) link.href = url;
        }
      })
      .catch(() => {});
  });
})();
