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

  document.addEventListener("DOMContentLoaded", () => {
    const button = document.querySelector("[data-language-toggle]");
    button.hidden = false;
    button.addEventListener("click", () => {
      const lang = root.lang === "ko" ? "en" : "ko";
      setLanguage(lang);
      try { localStorage.setItem("barshelf-lang", lang); } catch {}
    });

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
