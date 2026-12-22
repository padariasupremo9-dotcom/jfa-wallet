import { cp, mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(fileURLToPath(new URL("..", import.meta.url)));
const output = resolve(root, "dist");
const supabaseUrl = (process.env.SUPABASE_URL || "").trim();
const supabaseAnonKey = (process.env.SUPABASE_ANON_KEY || "").trim();

if (Boolean(supabaseUrl) !== Boolean(supabaseAnonKey)) {
  throw new Error("Set both SUPABASE_URL and SUPABASE_ANON_KEY, or leave both empty.");
}
if (supabaseUrl) {
  const url = new URL(supabaseUrl);
  if (url.protocol !== "https:") throw new Error("Production Supabase URL must use HTTPS.");
}

await rm(output, { recursive: true, force: true });
await mkdir(resolve(output, "assets"), { recursive: true });
for (const file of ["index.html", "styles.css", "app.js", "manifest.webmanifest", "service-worker.js"]) {
  await cp(resolve(root, file), resolve(output, file));
}
await cp(resolve(root, "assets"), resolve(output, "assets"), { recursive: true });
await writeFile(resolve(output, "config.js"), `window.JFA_CONFIG = Object.freeze(${JSON.stringify({
  supabaseUrl,
  supabaseAnonKey,
})});\n`);
await writeFile(resolve(output, ".nojekyll"), "");

const manifest = JSON.parse(await readFile(resolve(output, "manifest.webmanifest"), "utf8"));
if (!manifest.name || !manifest.start_url || !manifest.icons?.length) {
  throw new Error("The installable app manifest is missing required fields.");
}
console.log(`Built JFA WALLET into ${output}${supabaseUrl ? " (Supabase configured)" : " (backend setup required)"}.`);
