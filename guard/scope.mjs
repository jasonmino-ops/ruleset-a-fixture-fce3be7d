import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const [base, head, merge] = process.argv.slice(2);
const git = (...args) => execFileSync('git', args, { encoding: 'utf8' }).trimEnd();

for (const sha of [base, head, merge]) {
  assert.match(sha ?? '', /^[0-9a-f]{40}$/);
}
assert.equal(git('rev-parse', 'HEAD'), base, 'Policy must execute from the trusted base');
assert.deepEqual(git('rev-list', '--parents', '-n', '1', merge).split(' '), [merge, base, head]);
const paths = git('diff', '--no-renames', '--name-only', '-z', base, merge).split('\0').filter(Boolean);
assert.ok(!paths.includes('fixture/rejected.txt'), 'The synthetic rejected path is outside the fixture scope');
console.log('SYNTHETIC PROPOSAL MARKER', base, head, merge, paths.join(','));
