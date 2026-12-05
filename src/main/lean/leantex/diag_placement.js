// Scratch diagnostic (not for merging): run leantex.js in jsdom on rendered
// pages and report where each math block lands and what it contains.
const fs = require("fs"), path = require("path");
const { JSDOM } = require(process.env.JSDOM);
const [katexPath, siteDir, base, ...files] = process.argv.slice(2);
const katexSrc = fs.readFileSync(path.resolve(katexPath), "utf8");
const scripts = files.map((f) => fs.readFileSync(f, "utf8"));
const pages = [];
const walk = (d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) {
  const p = path.join(d, e.name);
  if (e.isDirectory()) walk(p); else if (e.name === "index.html") pages.push(p); } };
walk(siteDir);
for (const p of pages) {
  const rel = path.relative(siteDir, path.dirname(p));
  const dom = new JSDOM(fs.readFileSync(p, "utf8"), { url: `https://x/${base}/${rel}/`, runScripts: "outside-only" });
  const w = dom.window;
  w.eval(katexSrc);
  for (const s of scripts) w.eval(s);
  w.document.dispatchEvent(new w.Event("DOMContentLoaded"));
  const blocks = [...w.document.querySelectorAll(".leantex-math")];
  if (!blocks.length) continue;
  console.log(`\n=== ${rel}: ${blocks.length} math blocks`);
  for (const b of blocks) {
    const anc = []; let e = b.parentElement;
    while (e && anc.length < 4) { anc.push(e.tagName.toLowerCase() + (e.className ? "." + String(e.className).split(" ").join(".") : "")); e = e.parentElement; }
    const inCode = !!b.closest("pre, code");
    const prev = (b.previousElementSibling?.textContent || "").replace(/\s+/g, " ").slice(-90);
    const next = (b.nextElementSibling?.textContent || "").replace(/\s+/g, " ").slice(0, 60);
    const err = b.querySelectorAll(".katex-error").length;
    const text = b.textContent.replace(/\s+/g, " ").slice(0, 120);
    console.log(`- in=${anc.join(" < ")} inCode=${inCode} err=${err}\n    prev: …${prev}\n    next: ${next}…\n    math: ${text}`);
  }
}
