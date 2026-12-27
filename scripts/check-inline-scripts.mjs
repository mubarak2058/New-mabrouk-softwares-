import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const tempRoot = fs.mkdtempSync(path.join(os.tmpdir(), "mabrouk-inline-js-"));
const htmlFiles = [];
const jsFiles = [];

function walk(directory) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    if (entry.name === ".git" || entry.name === "node_modules") continue;
    const full = path.join(directory, entry.name);
    if (entry.isDirectory()) walk(full);
    else if (entry.isFile() && full.toLowerCase().endsWith(".html")) htmlFiles.push(full);
    else if (entry.isFile() && full.toLowerCase().endsWith(".js")) jsFiles.push(full);
  }
}

walk(root);
let checked = 0;
const failures = [];

try {
  for (const file of htmlFiles) {
    const html = fs.readFileSync(file, "utf8");
    const scripts = /<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi;
    let match;
    let scriptIndex = 0;

    while ((match = scripts.exec(html))) {
      const attributes = match[1];
      const source = match[2];
      if (!source.trim() || /\bsrc\s*=/.test(attributes)) continue;

      const type = (attributes.match(/\btype\s*=\s*["']([^"']+)["']/i)?.[1] || "").toLowerCase();
      if (type && !/^(?:module|text\/javascript|application\/javascript|text\/ecmascript|application\/ecmascript)$/.test(type)) continue;

      const temp = path.join(tempRoot, "inline-" + checked + "-" + scriptIndex++ + ".mjs");
      fs.writeFileSync(temp, source);
      checked++;
      try {
        execFileSync(process.execPath, ["--check", temp], { stdio: "pipe" });
      } catch (error) {
        const detail = error.stderr?.toString().trim() || error.message;
        failures.push(path.relative(root, file) + " inline script " + scriptIndex + ": " + detail);
      }
    }
  }
} finally {
  fs.rmSync(tempRoot, { recursive: true, force: true });
}

let externalChecked = 0;
for (const file of jsFiles) {
  try {
    execFileSync(process.execPath, ["--check", file], { stdio: "pipe" });
    externalChecked++;
  } catch (error) {
    const detail = error.stderr?.toString().trim() || error.message;
    failures.push(path.relative(root, file) + " external JavaScript: " + detail);
  }
}

console.log("Checked " + checked + " inline JavaScript blocks across " + htmlFiles.length + " HTML pages, plus " + externalChecked + " external JavaScript files.");
if (failures.length) {
  console.error("Inline JavaScript syntax check failed:");
  for (const failure of failures) console.error(" - " + failure);
  process.exit(1);
}
console.log("All inline JavaScript blocks passed syntax checks.");
