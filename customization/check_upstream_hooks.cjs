// Verifies that custom upstream integration anchors survived an upstream merge.
// Standard library only; runs in seconds locally and in CI flutter-check.
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const manifest = JSON.parse(
  fs.readFileSync(path.join(__dirname, 'upstream_hooks.json'), 'utf8'),
);

let checked = 0;
const failures = [];

for (const hook of manifest.hooks) {
  for (const [relFile, anchors] of Object.entries(hook.files)) {
    const abs = path.join(root, relFile);
    if (!fs.existsSync(abs)) {
      failures.push(`[MISSING FILE] hook=${hook.id} file=${relFile}`);
      continue;
    }
    const content = fs.readFileSync(abs, 'utf8');
    for (const anchor of anchors) {
      checked++;
      if (!content.includes(anchor)) {
        failures.push(
          `[MISSING ANCHOR] hook=${hook.id} (${hook.feature})\n  file: ${relFile}\n  anchor: ${anchor}`,
        );
      }
    }
  }
}

if (failures.length > 0) {
  console.error('Upstream integration hook check FAILED:');
  for (const f of failures) console.error('  ' + f);
  console.error(
    '\nRe-apply the matching custom hooks (see customization/UPGRADE.md and lib/features/node_speed_test/), then re-run this script.',
  );
  process.exit(1);
}
console.log(
  `Upstream integration hooks OK: ${checked} anchors across ${manifest.hooks.length} feature groups.`,
);
