import { build } from "esbuild";
import { mkdir, readFile, writeFile, copyFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { createHash } from "node:crypto";
import { gzipSync } from "node:zlib";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const outputDirectory = join(root, "dist/vendor");
await mkdir(outputDirectory, { recursive: true });
const result = await build({
  absWorkingDir: root,
  entryPoints: ["src/vendor.js"],
  outfile: "dist/vendor/ui.js",
  bundle: true,
  format: "esm",
  platform: "browser",
  target: ["es2020"],
  minify: true,
  treeShaking: true,
  legalComments: "linked",
  metafile: true,
  define: { "process.env.NODE_ENV": '"production"' },
  banner: { js: "/* FreePaste UI dependencies (motion, lenis, number-flow, lucide). Full licenses: ./licenses/ */" },
});

for (const output of Object.values(result.metafile.outputs)) {
  if (output.imports.length) throw new Error("Vendor bundle must have no external runtime imports");
}
const includedInputs = Object.values(result.metafile.outputs).flatMap(output =>
  Object.entries(output.inputs).filter(([, detail]) => detail.bytesInOutput > 0).map(([name]) => name)
);
if (includedInputs.some(name => /node_modules\/(react|react-dom)\//.test(name))) {
  throw new Error("Vendor bundle must stay framework-free");
}
const selectedIcons = includedInputs.filter(name => /lucide\/dist\/esm\/icons\//.test(name));
if (selectedIcons.length !== 10) {
  throw new Error(`Expected exactly 10 Lucide icons; bundled ${selectedIcons.length}`);
}

const dependencies = [
  ["lucide", "LICENSE"],
  ["motion", "LICENSE.md"],
  ["framer-motion", "LICENSE.md"],
  ["motion-dom", "LICENSE.md"],
  ["motion-utils", "LICENSE.md"],
  ["lenis", "LICENSE"],
  ["number-flow", "LICENSE.md"],
  ["tslib", "LICENSE.txt"],
];
const versions = {};
await mkdir(join(outputDirectory, "licenses"), { recursive: true });
for (const [name, license] of dependencies) {
  const packageDirectory = join(root, "node_modules", name);
  try {
    const metadata = JSON.parse(await readFile(join(packageDirectory, "package.json"), "utf8"));
    versions[name] = { version: metadata.version, license: metadata.license };
    await copyFile(join(packageDirectory, license), join(outputDirectory, "licenses", `${name}.txt`));
  } catch (err) {
    if (name !== "tslib") throw err;
  }
}
const source = await readFile(join(outputDirectory, "ui.js"));
const manifest = {
  entry: "ui.js",
  animationEntry: "motion",
  exports: [
    "animate", "spring", "stagger", "scroll", "hover", "press", "inView",
    "Lenis", "createIcons", "icons",
  ],
  dependencies: versions,
  bytes: source.byteLength,
  gzipBytes: gzipSync(source).byteLength,
  sha256: createHash("sha256").update(source).digest("hex"),
  icons: selectedIcons.map(name => name.split("/").at(-1).replace(/\.mjs$/, "")).sort(),
};
await writeFile(join(outputDirectory, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
console.log(JSON.stringify(manifest, null, 2));
