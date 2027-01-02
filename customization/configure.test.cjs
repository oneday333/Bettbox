const assert = require('node:assert/strict');
const test = require('node:test');
const {renderConfiguration} = require('./configure.cjs');
const config = require('./config.json');
const upstream = require('./upstream.json');

test('disabling node speed tests keeps the installed application identity', () => {
  const on = renderConfiguration({...config, nodeSpeedTestEnabled: true}, upstream);
  const off = renderConfiguration({...config, nodeSpeedTestEnabled: false}, upstream);
  assert.equal(on.version, off.version);
  assert.equal(
    on.generated.replace('nodeSpeedTestEnabled = true', 'nodeSpeedTestEnabled = false'),
    off.generated,
  );
  assert.ok(off.generated.includes(JSON.stringify(config.applicationId)));
  assert.ok(off.generated.includes(JSON.stringify(config.appName)));
});

test('custom update policy stays disabled independently of feature switches', () => {
  for (const nodeSpeedTestEnabled of [true, false]) {
    const {generated} = renderConfiguration({...config, nodeSpeedTestEnabled}, upstream);
    assert.ok(generated.includes('inAppUpdatesEnabled = false'));
    assert.ok(generated.includes(JSON.stringify(config.updateRepository)));
    assert.ok(!generated.includes(JSON.stringify(upstream.repository)));
  }
});

test('configuration rejects routing custom updates back to the upstream repository', () => {
  for (const updateRepository of [upstream.repository, upstream.repository.toUpperCase()]) {
    assert.throws(() => renderConfiguration({
      ...config, updateRepository,
    }, upstream), /Invalid customization/);
  }
});
