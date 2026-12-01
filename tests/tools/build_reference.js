// Builds tests/reference/forever_ref.json from third-party references (not committed):
//   node tools/build_reference.js <wow-ui-source checkout (forever branch)> <forever_api.json>
// The UI source is parsed as text only; nothing from it is executed.
'use strict';
const fs = require('fs');
const path = require('path');
const [uiDir, capturePath] = process.argv.slice(2);
if (!uiDir || !capturePath) { console.error('usage: node tools/build_reference.js <uiDir> <forever_api.json>'); process.exit(2); }

function walk(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = path.join(dir, e.name);
    return e.isDirectory() ? walk(p) : [p];
  });
}
const docsDir = path.join(uiDir, 'Interface', 'AddOns', 'Blizzard_APIDocumentationGenerated');
const docFunctions = new Set();
const docEvents = new Set();
for (const f of fs.readdirSync(docsDir).filter((n) => n.endsWith('.lua'))) {
  const src = fs.readFileSync(path.join(docsDir, f), 'utf8');
  const nsm = src.match(/Namespace\s*=\s*"([A-Za-z0-9_]+)"/);
  const re = /Name\s*=\s*"([A-Za-z0-9_]+)",\s*Type\s*=\s*"Function"/g;
  let m;
  while ((m = re.exec(src))) docFunctions.add(nsm ? nsm[1] + '.' + m[1] : m[1]);
  const ev = /LiteralName\s*=\s*"([A-Z0-9_]+)"/g;
  while ((m = ev.exec(src))) docEvents.add(m[1]);
}
const templates = new Set();
for (const f of walk(path.join(uiDir, 'Interface')).filter((p) => p.endsWith('.xml'))) {
  const src = fs.readFileSync(f, 'utf8');
  const re = /<[A-Za-z]+\s+name="([A-Za-z0-9_]+)"[^>]*virtual="true"/g;
  let m;
  while ((m = re.exec(src))) templates.add(m[1]);
}
const cap = JSON.parse(fs.readFileSync(capturePath, 'utf8'));
const out = {
  uiVersion: fs.existsSync(path.join(uiDir, 'version.txt')) ? fs.readFileSync(path.join(uiDir, 'version.txt'), 'utf8').trim() : null,
  capture: cap.client,
  captureFunctions: cap.functions,
  captureFrames: cap.frames,
  captureNamespaces: cap.namespaces,
  docFunctions: [...docFunctions].sort(),
  docEvents: [...docEvents].sort(),
  templates: [...templates].sort(),
};
const dest = path.join(__dirname, '..', 'reference');
fs.mkdirSync(dest, { recursive: true });
fs.writeFileSync(path.join(dest, 'forever_ref.json'), JSON.stringify(out));
console.log(`reference: UI ${out.uiVersion}, capture build ${cap.client && cap.client.build}, ${out.docFunctions.length} doc functions, ${out.docEvents.length} events, ${out.templates.length} templates`);
