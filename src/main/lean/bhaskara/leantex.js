// Typesets LeanTeX output with KaTeX on the literate pages.
//
// 1. The output of `#math` (a `$$ … $$` info message) replaces itself.
// 2. If `math-index.js` defined `window.LEAN_MATH` (see LeanTeX.Index), each
//    declaration of the module shown on this page gets its statement typeset
//    under it. Verso gives a definition site the id `Mod___name` (dots as
//    `___`); failing that, a declaration's first token on its own module's page
//    is its definition site, since Lean does not allow a use before it.
// 3. If `mini-math-index.js` defined `window.MINI_MATH` (MiniLean), each
//    `mini_def` / `mini_theorem` / `mini_inductive` on its module's page gets
//    its mathematics typeset under it, found by the declaration's own text.
document.addEventListener("DOMContentLoaded", () => {
  const katex = window.katex;
  if (!katex) return;
  const render = (tex) => {
    const div = document.createElement("div");
    div.className = "leantex-math";
    div.style.overflowX = "auto";
    div.style.padding = "0.5em 0";
    katex.render(tex, div, { throwOnError: false, displayMode: true });
    return div;
  };
  for (const pre of document.querySelectorAll("pre.lean-output")) {
    const tex = pre.textContent.trim();
    if (tex.length > 4 && tex.startsWith("$$") && tex.endsWith("$$")) {
      pre.replaceWith(render(tex.slice(2, -2)));
    }
  }
  const path = decodeURIComponent(location.pathname).replace(/index\.html$/, "");
  const onPage = (mod) => path.endsWith("/" + mod.split(".").join("/") + "/");
  const mini = window.MINI_MATH;
  if (mini) {
    const declRe = /^\s*(?:\/--[\s\S]*?-\/\s*)?mini_(?:def|theorem|inductive)\s+([A-Za-z_][\w.']*)/;
    for (const item of document.querySelectorAll(".code-box > *")) {
      const m = declRe.exec(item.textContent);
      if (!m) continue;
      const entry = mini[m[1]];
      if (entry && onPage(entry[0])) item.after(render(entry[1]));
    }
  }
  const index = window.LEAN_MATH;
  if (!index) return;
  const lastAfter = new Map(); // code item -> last math block inserted after it
  const firstUse = new Map();
  for (const tok of document.querySelectorAll('.token[data-binding^="const-"]')) {
    const name = tok.dataset.binding.slice("const-".length);
    if (!firstUse.has(name)) firstUse.set(name, tok);
  }
  const found = [];
  for (const [name, entry] of Object.entries(index)) {
    if (!onPage(entry[0])) continue;
    const tok = document.getElementById(name.split(".").join("___")) || firstUse.get(name);
    if (tok) found.push([tok, entry[1]]);
  }
  // in page order, so declarations sharing a code block keep their order
  found.sort((a, b) =>
    a[0].compareDocumentPosition(b[0]) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1);
  for (const [tok, tex] of found) {
    const item = tok.closest(".code-box > *") || tok.closest("pre") || tok;
    const anchor = lastAfter.get(item) || item;
    const div = render(tex);
    anchor.after(div);
    lastAfter.set(item, div);
  }
});
