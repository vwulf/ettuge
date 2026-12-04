// Typesets the output of `#math` (a `$$ … $$` info message) with KaTeX.
document.addEventListener("DOMContentLoaded", () => {
  const katex = window.katex;
  if (!katex) return;
  for (const pre of document.querySelectorAll("pre.lean-output")) {
    const tex = pre.textContent.trim();
    if (tex.length > 4 && tex.startsWith("$$") && tex.endsWith("$$")) {
      const div = document.createElement("div");
      div.className = "leantex-math";
      div.style.overflowX = "auto";
      div.style.padding = "0.5em 0";
      katex.render(tex.slice(2, -2), div, { throwOnError: false, displayMode: true });
      pre.replaceWith(div);
    }
  }
});
