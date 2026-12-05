// Checks that every formula the companion pages typeset is valid KaTeX.
//
//   node check_katex.js <katex.js> <rendered-site-dir> [index.js …]
//
// Formulas come from the `$$ … $$` outputs of `#math` (and `#mini_math`, …) in
// the rendered HTML, and from the math index files (`window.LEAN_MATH = {…}`).
// Any formula KaTeX rejects would show up raw on the page; this prints each one
// with where it came from, and exits 1 if there are any.
const fs = require("fs");
const path = require("path");
const [katexPath, siteDir, ...indexFiles] = process.argv.slice(2);
const katex = require(path.resolve(katexPath));

const unescape = (s) => s.replace(/<[^>]*>/g, "")
  .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"')
  .replace(/&#x27;/g, "'").replace(/&#39;/g, "'").replace(/&amp;/g, "&");

const formulas = []; // [where, tex]
const walk = (d) => {
  for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    const p = path.join(d, e.name);
    if (e.isDirectory()) walk(p);
    else if (e.name.endsWith(".html")) {
      const html = fs.readFileSync(p, "utf8");
      for (const m of html.matchAll(/<pre class="lean-output[^"]*"[^>]*>([\s\S]*?)<\/pre>/g)) {
        const t = unescape(m[1]).trim();
        if (t.length > 4 && t.startsWith("$$") && t.endsWith("$$"))
          formulas.push([path.relative(siteDir, p), t.slice(2, -2)]);
      }
    }
  }
};
if (siteDir && fs.existsSync(siteDir)) walk(siteDir);
for (const f of indexFiles) {
  if (!fs.existsSync(f)) continue;
  const src = fs.readFileSync(f, "utf8");
  const json = src.slice(src.indexOf("{"), src.lastIndexOf("}") + 1);
  for (const [name, entry] of Object.entries(JSON.parse(json)))
    formulas.push([`${f}: ${name}`, entry[1]]);
}

// Valid KaTeX can still be wrong to read. Known ways the generated LaTeX has
// gone wrong before, each a bug in the printer, not in the mathematics:
const lints = [
  [/\\mathrm\{[^{}]*_\{/, "an underscore in a name read as a subscript (write \\_ in \\mathrm)"],
  [/match(\\_|_)\d/, "one of Lean's internal match helpers (show the signature instead)"],
  [/(^|[^\w.])a\.\d+\b/, "an unnamed argument printed as a.0 (name it, or show its type)"],
];

let bad = 0;
for (const [where, tex] of formulas) {
  for (const [re, why] of lints) {
    if (re.test(tex)) {
      bad++;
      console.log(`✗ ${where}\n  ${why}\n  ${tex.slice(0, 400)}\n`);
    }
  }
  try {
    katex.renderToString(tex, { throwOnError: true, displayMode: true, strict: "ignore" });
  } catch (e) {
    bad++;
    console.log(`✗ ${where}\n  ${e.message.split("\n")[0]}\n  ${tex.slice(0, 400)}\n`);
  }
}
console.log(`${formulas.length} formulas, ${bad} problems (rejected by KaTeX, or a known printer bug)`);
process.exit(bad ? 1 : 0);
