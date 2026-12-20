#!/usr/bin/env node
// Scenario tests for workflows/implement-review-verify.js: scripted replies on a mock
// runtime, one readable case per rule, then tables for input validation and for the
// formats that agents and scripts exchange with it. model-check-workflow.js covers the
// combinations of outcomes.
// Run: node scripts/test-implement-review-verify.js [--source <copy of the workflow>]
'use strict'
const fs = require('fs')
const os = require('os')
const path = require('path')
const { spawnSync } = require('child_process')
const m = require('./model-check-workflow.js')

const at = process.argv.indexOf('--source')
const SRC = fs.readFileSync(at > 0 ? process.argv[at + 1] : m.WORKFLOW, 'utf8')
const script = m.compile(SRC)
const HOME = { plugin_root: '/plugin', workdir: m.ROOT, state_file: '/repo/.claude/orchestration.local.md' }

// Replies are consumed per role in order, as objects or (ctx) => object; a role without
// scripted replies answers as a healthy agent would. ctx: { v, ids, scope, prompt }.
// `world.version` is the content of the directory: Loid's healthy pass adds one, and a
// scripted Loid reply does too unless it is marked { idle: true }. A check can leave a file
// behind with ctx.world.written++. Reviewers see the state of the last probe.
async function run(replies, args = {}, world = { version: 0, written: 0 }) {
  const queues = Object.fromEntries(Object.entries(replies).map(([k, v]) => [k, v.slice()]))
  const calls = []
  const agent = async (prompt, options) => {
    const who = options.label.replace(/ r\d+$/, '').replace(/^Loid:.*/, 'Loid')
    const queue = queues[who]
    const next = queue && queue.length ? queue.shift() : undefined
    if (who === 'Loid' && !(next && next.idle)) world.version++
    const state = m.stateOf(world.version, world.written)
    if (who === 'Probe start' || who === 'Probe') world.probed = state
    const v = who.startsWith('Probe after') ? state : world.probed
    const ctx = { v, world, prompt, scope: m.idsOf(v, prompt.includes(`fix-${v}.diff`)), ids: m.idsIn(prompt, who.startsWith('Vote') ? 'F' : 'B') }
    calls.push({ who, prompt, options })
    if (next !== undefined) return typeof next === 'function' ? next(ctx) : next
    if (who === 'Probe start' || who === 'Probe') return m.probeReply(v, prompt)
    if (who.startsWith('Probe after')) return m.recheckReply(v, prompt)
    if (who === 'Loid') return fixed(ctx)
    if (who.startsWith('Lawliet')) return m.lawlietReply(v, ctx.scope)
    if (who.startsWith('Alphonse')) return m.alphonseReply(v)
    if (who === 'Codex') return m.codexReply()
    if (who.startsWith('Lens')) return m.panelReply(ctx.scope)
    if (who.startsWith('Vote')) return { ...ctx.scope, votes: ctx.ids.map(id => ({ id, vote: 'ACCEPT', reason: 'real' })) }
    throw new Error(`unexpected dispatch ${options.label}`)
  }
  const launch = args === null ? undefined : { intent: 'Goal: test task', ...HOME, ...args }
  const result = await script(agent, m.parallel, () => {}, () => {}, launch)
  // again(replies, over): relaunch with what this launch returned, in the same directory.
  const again = (more, over = {}, how = {}) => run(more, { ...m.relaunchArgs(launch, result, how), ...over }, world)
  return { result, calls, world, again, of: who => calls.filter(c => c.who === who) }
}

let failed = 0
let count = 0
async function test(name, fn) {
  count++
  try { await fn(); console.log(`  ✓ ${name}`) } catch (e) { failed++; console.log(`  ✗ ${name}: ${e.message}`) }
}
const eq = (a, b, what) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: expected ${JSON.stringify(b)}, got ${JSON.stringify(a)}`) }
const has = (s, part, what) => { if (!String(s).includes(part)) throw new Error(`${what || 'text'} lacks "${part}": ${String(s).slice(0, 300)}`) }
const lacks = (s, part, what) => { if (String(s).includes(part)) throw new Error(`${what || 'text'} contains "${part}"`) }
const err = (file, line) => m.finding('ERROR', line, file)
const warn = (file, line) => m.finding('WARNING', line, file)
const fixed = (ctx, over = {}) => m.loidReply({ items: ctx.ids.map(id => ({ id, item: id, status: 'done' })), ...over })
const idle = Object.assign(ctx => fixed(ctx), { idle: true })  // reports everything done, changes nothing
const law = (findings, over = {}) => ctx => m.lawlietReply(ctx.v, ctx.scope, { verdict: findings.length ? 'NEEDS_CHANGES' : 'APPROVED', findings, ...over })
const lens = (...findings) => ctx => m.panelReply(ctx.scope, { verdict: findings.length ? 'NEEDS_CHANGES' : 'APPROVED', findings })
const alph = over => ctx => m.alphonseReply(ctx.v, over)
const elsewhere = over => ctx => m.alphonseReply(ctx.v, { target: m.target(ctx.v, { root: '/main', root_id: '1:1' }), ...over })
const ballot = votes => ctx => ({ ...ctx.scope, votes: Object.entries(votes).map(([id, vote]) => ({ id, vote, reason: `${vote} because` })) })
const codex = (verdict, raw, over = {}) => m.codexReply({ verdict, raw: `${verdict}\n${raw}`, ...over })
const testsFailing = { overall: 'FAILED', checks: [m.failedCheck('tests'), m.passed('build')], failures: [{ gate: 'tests', issue: 'tests/t.py::test_a', preexisting: false }] }
const writing = over => ctx => { ctx.world.written++; return m.alphonseReply(ctx.v, over) }  // leaves a report file behind
const gates = result => Object.fromEntries(result.checks.map(c => [c.gate, c.state]))

async function scenarios() {
  console.log('happy path and round cap')
  await test('all gates pass on the first review: complete, status first in the envelope', async () => {
    const { result, of } = await run({})
    eq([result.status, result.rounds_used, of('Codex').length, result.caveats, result.review_degraded], ['complete', 0, 0, [], []], 'result')
    eq(Object.keys(result).slice(0, 4), ['status', 'reason', 'caveats', 'open_findings'], 'envelope order')
    eq(gates(result), { tests: 'pass', types: 'pass', lint: 'pass', build: 'pass' }, 'checks')
    eq([result.root, result.review_base, result.tree], [m.ROOT, m.treeOf(0), m.treeOf(1)], 'root, base and tree')
    eq([result.reviewed_id, result.files_path], [m.reviewedOf(1), `${m.ROOT}/.claude/agent-flow-diff/1.files`], 'what the Phase 6 re-check needs')
  })
  await test('a finding is fixed in one round: INFO stays out, the re-review reads the fix diff', async () => {
    const { result, of } = await run({ Lawliet: [law([err('a.ts', 3), m.finding('INFO', 1, 'b.ts')])] })
    eq([result.status, result.rounds_used], ['complete', 1], 'status')
    has(of('Loid')[1].prompt, 'B1 ERROR a.ts:3 [lawliet]', 'fix prompt'); lacks(of('Loid')[1].prompt, 'b.ts:1', 'fix prompt')
    has(of('Probe')[1].prompt, `--base ${m.treeOf(0)} --fix-base ${m.treeOf(1)}`, 'round 1 probe')
    has(of('Lawliet')[1].prompt, 'fix-2.diff', 're-review scope'); has(of('Lawliet')[1].prompt, 'a.ts:3', 're-review list')
  })
  await test('fast stops after one fix round: capped', async () => {
    const { result, of } = await run({ Lawliet: [law([err('a.ts', 3)]), law([err('a.ts', 3)])] }, { profile: 'fast' })
    eq([result.status, of('Loid').length, result.codex_only], ['capped', 2, false], 'status')
  })
  await test('a falling ERROR count at the cap earns exactly one extra round', async () => {
    const three = law([err('a.ts', 1), err('b.ts', 2), err('c.ts', 3)])
    const { result, of } = await run({ Lawliet: [three, law([err('a.ts', 1), err('b.ts', 2)]), law([err('a.ts', 1)]), law([])] }, { profile: 'fast' })
    eq([result.status, of('Loid').length], ['capped', 3], 'status')
  })

  console.log('directory and fingerprints')
  await test('every role is told the target root, quoted for the shell', async () => {
    const { calls } = await run({}, { workdir: "/w/it's", panel: ['security'] })
    has(calls[0].prompt, `--workdir '/w/it'\\''s'`, 'probe command')
    for (const c of calls.filter(x => ['Loid', 'Lawliet', 'Alphonse'].includes(x.who))) has(c.prompt, `cd '${m.ROOT}' && `, c.who)
  })
  await test('Lawliet and Alphonse get the fingerprint command and how to judge old failures', async () => {
    const { of } = await run({})
    for (const who of ['Lawliet', 'Alphonse']) {
      has(of(who)[0].prompt, `cd '${m.ROOT}' && bash '/plugin/scripts/workdir-probe.sh' --workdir "$(pwd -P)" --reviewed '${m.ROOT}/.claude/agent-flow-diff/1.files'`, who)
      has(of(who)[0].prompt, 'right before your first check and once right after your last one', who)
      has(of(who)[0].prompt, 'no installed dependencies and no withheld files', who); has(of(who)[0].prompt, 'same error message', who)
      lacks(of(who)[0].prompt, m.reviewedOf(1), `${who} is not told the expected value`)
    }
  })
  await test('a bad workdir is refused before Loid', async () => {
    const { result, calls } = await run({ 'Probe start': [{ ok: false, error: 'not a directory: /nope' }] })
    eq([result.status, calls.length], ['blocked', 1], 'status'); has(result.reason, 'not a directory')
  })
  await test('without workdir the session directory is probed and that is a caveat', async () => {
    const { result, calls } = await run({}, { workdir: undefined })
    has(calls[0].prompt, '--workdir "$(pwd -P)"', 'probe'); has(result.caveats.join(), 'no workdir was passed', 'caveats')
  })
  await test('Loid working elsewhere is blocked before review', async () => {
    const { result, of } = await run({ Loid: [m.loidReply({ root: '/main/checkout' })] })
    eq([result.status, of('Lawliet').length], ['blocked', 0], 'status'); has(result.reason, '/main/checkout')
  })
  await test('claimed work without a changed file is blocked', async () => {
    const { result, of } = await run({ Loid: [idle], Probe: [ctx => m.probeReply(ctx.v, ctx.prompt, { withheld_secrets: 1 })] })
    eq([result.status, of('Lawliet').length], ['blocked', 0], 'status'); has(result.reason, 'never reviewed')
    has(result.caveats.join(), 'secret-like', 'caveats')
  })
  await test('what the probe could not show becomes a caveat; unreadable files are named to reviewers', async () => {
    const { result, of } = await run({ Probe: [ctx => m.probeReply(ctx.v, ctx.prompt, { notes: ['2 submodules have edits'], unreadable: ['gen/x.bin'] })] }, { panel: ['tests'] })
    has(result.caveats.join(), '2 submodules have edits', 'caveats'); has(result.caveats.join(), 'gen/x.bin', 'caveats')
    for (const who of ['Lawliet', 'Lens tests']) has(of(who)[0].prompt, 'read them directly: gen/x.bin', who)
  })
  await test('withheld files are counted from the start of the run', async () => {
    const { of } = await run({})
    has(of('Probe')[0].prompt, `--withheld-base ${m.hex('ee', 0)}`, 'probe')
    const none = await run({ 'Probe start': [m.probeReply(0, '', { withheld_id: '' })] })
    lacks(none.of('Probe')[0].prompt, '--withheld-base', 'probe')
  })
  await test('checks from another root prove nothing: one retry, then unverified', async () => {
    const { result, of } = await run({ Alphonse: [elsewhere()], 'Alphonse retry': [elsewhere()] })
    eq([result.status, of('Alphonse retry').length, of('Loid').length], ['unverified', 1, 1], 'status')
    has(result.reason, 'no_evidence'); has(result.reason, '/main')
    has(of('Alphonse retry')[0].prompt, 'tests (ran in /main', 'retry prompt names the gap')
  })
  await test('a failure in another root never goes to Loid; a good retry completes', async () => {
    const { result, of } = await run({ Alphonse: [elsewhere(testsFailing)] })
    eq([result.status, of('Loid').length], ['complete', 1], 'status')
  })
  await test('files that the checks write are a caveat, changed reviewed files are not evidence', async () => {
    const { result } = await run({ Alphonse: [writing({})] })
    eq([result.status, result.tree], ['complete', m.treeOf('1c1')], 'status and tree'); has(result.caveats.join(), 'outside the review', 'caveats')
    const edited = ctx => m.alphonseReply(ctx.v, { target: m.target(ctx.v, { reviewed_after: m.hex('ef', 1) }) })
    eq((await run({ Alphonse: [edited], 'Alphonse retry': [edited] })).result.status, 'unverified', 'edited while a check ran')
  })
  await test('an edit after the review takes the good results with it', async () => {
    const edited = ctx => { if (ctx.world.version < 2) ctx.world.version = 2; return m.recheckReply(2, ctx.prompt, { changed_reviewed: ['report/junit.xml'] }) }
    const { result, of } = await run({ 'Probe after': [edited], 'Probe after again': [edited] })
    eq([result.status, result.gap, result.tree], ['unverified', 'no_evidence', m.treeOf(2)], 'status')
    has(result.reason, 'changed after the review began: report/junit.xml. If they are output of the checks, add them to .gitignore')
    has(of('Probe after')[0].prompt, `--reviewed '${m.ROOT}/.claude/agent-flow-diff/1.files'`, 'probe')
    for (const lost of [null, { ok: false, error: 'E42' }, ctx => m.recheckReply(ctx.v, ctx.prompt, { root_id: '1:1' })]) {
      const gone = (await run({ 'Probe after': [lost], 'Probe after again': [lost], Lawliet: [law([err('a.ts', 3)])] })).result
      eq([gone.status, gone.tree, gone.open_findings.length], ['blocked', '', 1], 'without that probe')
    }
  })
  await test('P3: the probe after the checks is asked once more when it is lost or miscopied', async () => {
    for (const slip of [null, ctx => m.recheckReply(ctx.v, ctx.prompt, { reviewed_id: m.hex('b7', 1) }), ctx => m.recheckReply(ctx.v, ctx.prompt, { tree: '' })]) {
      const { result, of } = await run({ 'Probe after': [slip] })
      eq([result.status, of('Probe after again').length, result.tree], ['complete', 1, m.treeOf(1)], 'status')
    }
    eq((await run({})).of('Probe after again').length, 0, 'not when it is fine')
  })
  await test('a diff measured from another base is refused', async () => {
    const { result, of } = await run({ Probe: [ctx => m.probeReply(ctx.v, ctx.prompt, { base: m.hex('ac', 1) })] })
    eq([result.status, of('Lawliet').length], ['blocked', 0], 'status'); has(result.reason, 'measured the change from')
  })
  await test('outside git only the root is compared, and that is degraded', async () => {
    const { result, of } = await run({ 'Probe start': [m.noGitReply()], Probe: [m.noGitReply()] }, { codex: true })
    eq(result.status, 'complete', 'status'); has(result.review_degraded.join(), 'not a git repository', 'degraded'); eq(of('Codex').length, 0, 'no Codex without a diff')
  })

  console.log('verification gate')
  await test('a fresh test failure is blocking even when Lawliet approves', async () => {
    const { result, of } = await run({ Alphonse: [alph(testsFailing)] })
    eq([result.status, result.rounds_used], ['complete', 1], 'status'); has(of('Loid')[1].prompt, 'tests/t.py::test_a', 'fix prompt')
  })
  await test('FE1: a verdict that contradicts its checks puts all of them in doubt', async () => {
    const answersTestsOnly = alph({ checks: [m.passed('tests')] })
    const { result, of } = await run({ Alphonse: [alph({ overall: 'FAILED' })], 'Alphonse retry': [answersTestsOnly] })
    has(of('Alphonse retry')[0].prompt, 'tests (overall FAILED', 'retry'); has(of('Alphonse retry')[0].prompt, 'build (overall FAILED', 'retry')
    eq([result.status, result.gap, gates(result).build], ['unverified', 'no_evidence', 'none'], 'build is not proven')
  })
  await test('N2: FAILED without a failed check puts every good result in doubt, next to a missing one too', async () => {
    const notRun = { gate: 'build', status: 'not_run', evidence: '' }
    const first = alph({ overall: 'FAILED', checks: [m.passed('tests'), notRun] })
    const { result, of } = await run({ Alphonse: [first], 'Alphonse retry': [alph({ checks: [m.passed('build')] })] })
    has(of('Alphonse retry')[0].prompt, 'tests (overall FAILED', 'retry')
    eq([result.status, gates(result)], ['unverified', { tests: 'none', types: 'pass', lint: 'pass', build: 'pass' }], 'tests were never shown to pass')
    eq((await run({ Alphonse: [first] })).result.status, 'complete', 'a full second attempt settles it')
    const honest = await run({ Alphonse: [alph({ overall: 'NOT_VERIFIED', checks: [m.passed('tests'), notRun] })] })
    lacks(honest.of('Alphonse retry')[0].prompt, 'tests (', 'a missing check explains NOT_VERIFIED')
  })
  await test('check results of one round say nothing about the next', async () => {
    const { result } = await run({ Alphonse: [alph(testsFailing)], Loid: [m.loidReply(), m.loidReply({ status: 'blocked', blocker: 'npm broke' })] })
    eq([result.status, result.checks, result.open_findings.length], ['blocked', [], 1], 'after a fix round that ended early')
  })
  await test('a failed lint check blocks by itself and is never voted on', async () => {
    const lint = law([], { verdict: 'NEEDS_CHANGES', checks: [m.passed('types'), m.failedCheck('lint')] })
    const { result, calls } = await run({ Lawliet: [lint, lint, lint] }, { panel: ['security'] })
    eq([result.status, result.open_findings[0].gate, calls.filter(c => c.who.startsWith('Vote')).length], ['capped', 'lint', 0], 'status')
  })
  await test('an environment block is unverified, also when it is listed as a failure', async () => {
    const blocked = { overall: 'ENVIRONMENT_BLOCKED', checks: [m.envBlocked('tests', { env_signature: 'requires-python >=3.12' }), m.passed('build')] }
    for (const failures of [[], [{ gate: 'tests', issue: 'cannot start python', preexisting: false }]]) {
      const { result, of } = await run({ Alphonse: [alph({ ...blocked, failures })] })
      eq([result.status, result.gap, of('Loid').length], ['unverified', 'environment_blocked', 1], 'status'); has(result.reason, 'requires-python >=3.12')
    }
    const unsigned = alph({ overall: 'ENVIRONMENT_BLOCKED', checks: [m.envBlocked('tests', { env_signature: '' }), m.passed('build')] })
    eq((await run({ Alphonse: [unsigned] })).of('Alphonse retry').length, 1, 'without an error line it is no answer')
  })
  await test('a missing tool is unverified whoever reports it, and not sent to Loid', async () => {
    const lawliet = law([], { verdict: 'NEEDS_CHANGES', checks: [m.toolMissing('types'), m.passed('lint')] })
    const alphonse = alph({ overall: 'NOT_VERIFIED', checks: [m.passed('tests'), m.passed('build'), m.toolMissing('types')] })
    for (const replies of [{ Lawliet: [lawliet] }, { Alphonse: [alphonse] }]) {
      const { result, of } = await run(replies)
      eq([result.status, result.gap, of('Loid').length], ['unverified', 'tool_missing', 1], 'status')
    }
  })
  await test('only failures from before the change: unverified, and named', async () => {
    const { result, of } = await run({ Alphonse: [alph({ ...testsFailing, failures: [{ gate: 'tests', issue: 'old.py::test_old', preexisting: true }] })] })
    eq([result.status, result.gap, of('Loid').length], ['unverified', 'preexisting_failures', 1], 'status'); has(result.reason, 'old.py::test_old')
  })
  await test('a failure without its age, or one more than the listed old ones, is new', async () => {
    const noAge = { ...testsFailing, failures: [{ gate: 'tests', issue: 'which.py::test' }] }
    has((await run({ Alphonse: [alph(noAge)] })).of('Loid')[1].prompt, 'which.py::test', 'fix prompt')
    const hidden = { overall: 'FAILED', checks: [m.failedCheck('tests'), { ...m.failedCheck('tests'), command: 'e2e', evidence: 'e2e crashed' }, m.passed('build')], failures: [{ gate: 'tests', issue: 'old unit', preexisting: true }] }
    has((await run({ Alphonse: [alph(hidden)] })).of('Loid')[1].prompt, 'e2e crashed', 'fix prompt')
  })
  await test('no tests at all: complete with the no_tests caveat only if the probe agrees', async () => {
    const none = alph({ checks: [m.notConfigured('tests'), m.passed('build')] })
    const agreed = await run({ Probe: [ctx => m.probeReply(ctx.v, ctx.prompt, { configured: { ...m.ALL, tests: false } })], Alphonse: [none] })
    eq(agreed.result.status, 'complete', 'agreed'); has(agreed.result.caveats.join(), 'no_tests', 'caveats')
    eq((await run({ Alphonse: [none], 'Alphonse retry': [none] })).result.status, 'unverified', 'disputed')
  })
  await test('a missing test count is a caveat, zero tests are no evidence', async () => {
    const counted = n => alph({ checks: [m.passed('tests', { tests_run: n }), m.passed('build')] })
    const missing = await run({ Alphonse: [counted(undefined)] })
    eq([missing.result.status, missing.of('Alphonse retry').length], ['complete', 0], 'no count'); has(missing.result.caveats.join(), 'test count not reported', 'caveats')
    eq((await run({ Alphonse: [counted(0)], 'Alphonse retry': [counted(0)] })).result.gap, 'no_evidence', 'zero tests')
  })
  await test('a pass needs a command and exit code 0', async () => {
    const tests = over => alph({ checks: [m.passed('tests', over), m.passed('build')] })
    eq((await run({ Alphonse: [tests({ command: '' })] })).of('Alphonse retry').length, 1, 'no command')
    eq((await run({ Alphonse: [tests({ exit_code: 2 })] })).result.rounds_used, 1, 'a non-zero exit is a failure')
  })
  await test('one failed command fails its gate, whatever else that gate or the other agent reports', async () => {
    for (const checks of [[m.passed('tests'), m.failedCheck('tests'), m.passed('build')], [m.failedCheck('tests'), m.passed('tests'), m.passed('build')], [m.passed('tests'), m.passed('build'), m.failedCheck('lint')]]) {
      const { result, of } = await run({ Alphonse: [alph({ overall: 'FAILED', checks })] })
      eq([result.status, result.rounds_used], ['complete', 1], 'status'); has(of('Loid')[1].prompt, 'broke', 'fix prompt')
    }
  })
  await test('a retry can add bad news about another gate but not improve it', async () => {
    const replies = { Lawliet: [law([], { checks: [m.toolMissing('lint'), m.passed('types')] })], Alphonse: [elsewhere()] }
    const pass = await run({ ...replies, 'Alphonse retry': [alph({ checks: ['tests', 'build', 'lint'].map(g => m.passed(g)) })] })
    eq([pass.result.status, pass.result.gap], ['unverified', 'tool_missing'], 'a pass does not replace the missing tool')
    const broken = await run({ ...replies, 'Alphonse retry': [alph({ overall: 'ENVIRONMENT_BLOCKED', checks: [m.passed('tests'), m.passed('build'), m.envBlocked('types')] })] })
    eq(gates(broken.result), { tests: 'pass', types: 'env', lint: 'missing', build: 'pass' }, 'bad news is added')
    const milder = await run({ Lawliet: [law([], { checks: [m.envBlocked('lint'), m.passed('types')] })], Alphonse: [elsewhere()], 'Alphonse retry': [alph({ overall: 'NOT_VERIFIED', checks: [m.passed('tests'), m.passed('build'), m.toolMissing('lint')] })] })
    eq(gates(milder.result).lint, 'env', 'milder news does not replace it')
  })
  await test('failures past the first 20 are counted, not dropped', async () => {
    const failures = Array.from({ length: 23 }, (_, i) => ({ gate: 'tests', issue: `t${i}`, preexisting: false }))
    has((await run({ Alphonse: [alph({ ...testsFailing, failures })] })).of('Loid')[1].prompt, 'and 3 more failure(s)', 'fix prompt')
  })
  await test('a thrown dispatch ends in a status', async () => {
    const boom = () => { throw new Error('agent stalled on all 6 attempts') }
    eq((await run({ Loid: [boom] })).result.status, 'blocked', 'Loid')
    eq((await run({ 'Probe start': [boom] })).result.status, 'blocked', 'probe')
    eq((await run({ Lawliet: [boom] })).result.status, 'blocked', 'Lawliet')
    eq((await run({ Alphonse: [boom], 'Alphonse retry': [boom] })).result.status, 'unverified', 'Alphonse')
  })

  console.log('Lawliet')
  await test('FE2: without his review of the right diff, read to the end, nothing completes', async () => {
    for (const wrong of [{ scope_id: m.hex('ff', 1) }, { end_id: m.hex('ff', 1) }, { end_id: '' }]) {
      const { result, of } = await run({ Lawliet: [law([], wrong)], 'Lawliet again': [law([], wrong)] })
      eq([result.status, result.gap, of('Lawliet again').length, of('Loid').length], ['unverified', 'no_review', 1, 1], JSON.stringify(wrong))
      has(result.review_degraded.join(), 'round 0: lawliet', 'degraded')
      eq((await run({ Lawliet: [law([], wrong)] })).result.status, 'complete', 'a good second attempt is enough')
    }
  })
  await test('what his first attempt raised still counts', async () => {
    const { of } = await run({ Lawliet: [law([err('a.ts', 3)], { scope_id: 'bad', intent_mismatch: 'no endpoint' })] })
    has(of('Loid')[1].prompt, 'a.ts:3', 'fix prompt'); has(of('Loid')[1].prompt, 'no endpoint', 'fix prompt')
    const lint = await run({ Lawliet: [law([], { scope_id: 'bad', checks: [m.passed('types'), m.failedCheck('lint')] })] })
    has(lint.of('Loid')[1].prompt, 'lint broke', 'a failed check too')
  })
  await test('reviewers are told to read the diff to its last line and to cite paths as it does', async () => {
    const { of } = await run({ 'Lens tests': [lens(err('a.ts', 1))] }, { panel: ['tests'] })
    for (const who of ['Lawliet', 'Lens tests', 'Vote lawliet']) { has(of(who)[0].prompt, 'end_id from its last', who); has(of(who)[0].prompt, 'start at the top of the repository', who) }
  })
  await test('intent_mismatch blocks even next to other findings and an approval', async () => {
    const { of } = await run({ Lawliet: [law([warn('a.ts', 3)], { verdict: 'APPROVED', intent_mismatch: 'no endpoint was added' })] })
    has(of('Loid')[1].prompt, 'no endpoint was added', 'fix prompt'); has(of('Loid')[1].prompt, 'a.ts:3', 'fix prompt')
  })
  await test('NEEDS_CHANGES without a cited finding is not silently approved', async () => {
    const { result, of } = await run({ Lawliet: [law([], { verdict: 'NEEDS_CHANGES', summary: 'wrong approach' })] })
    eq(result.rounds_used, 1, 'a fix round ran'); has(of('Loid')[1].prompt, 'wrong approach', 'fix prompt')
  })
  const notRun = gate => ({ gate, status: 'not_run', evidence: '' })
  const objecting = checks => law([], { verdict: 'NEEDS_CHANGES', summary: 'removes the auth check', checks })
  await test('N3: only his own checks, with valid evidence, account for an objection without a finding', async () => {
    for (const foreign of [notRun('tests'), m.toolMissing('tests')]) {
      const reply = objecting([m.passed('types'), m.passed('lint'), foreign])
      const { result, of } = await run({ Lawliet: [reply], 'Alphonse retry': [alph({ checks: [m.passed('types'), m.passed('lint')] })] })
      eq([result.status, result.rounds_used], ['complete', 1], 'a fix round ran'); has(of('Loid')[1].prompt, 'removes the auth check', 'fix prompt')
    }
  })
  await test('P2: an objection that rests on checks without a valid target is asked again, never sent to Loid', async () => {
    const unclear = (check, where) => ctx => ({ ...objecting([check, m.passed('lint')])(ctx), target: m.target(ctx.v, where) })
    for (const reply of [unclear(m.failedCheck('types'), { root: '/main' }), unclear(m.toolMissing('types'), { reviewed_after: '' })]) {
      const once = await run({ Lawliet: [reply] })
      eq([once.result.status, once.of('Loid').length, once.of('Lawliet again').length], ['complete', 1, 1], 'a clear second answer settles it')
      has(once.result.review_degraded.join(), 'removes the auth check', 'degraded')
      const twice = await run({ Lawliet: [reply], 'Lawliet again': [reply], 'Alphonse retry': [alph({ checks: [m.passed('types'), m.passed('lint')] })] })
      eq([twice.result.status, twice.result.gap, twice.of('Loid').length], ['unverified', 'objection', 1], 'still unclear'); has(twice.result.reason, 'removes the auth check')
    }
    const cited = ctx => ({ ...law([err('a.ts', 3)], { checks: [m.failedCheck('types'), m.passed('lint')] })(ctx), target: m.target(ctx.v, { root: '/main' }) })
    const real = await run({ Lawliet: [cited] })
    eq([real.of('Lawliet again').length, real.of('Loid').length], [0, 2], 'a cited finding is clear')
  })
  await test('only his last reply can hold an objection; real objections and findings of the first still count', async () => {
    const early = (checks, over) => ctx => ({ ...objecting(checks)(ctx), end_id: 'bad', ...over })
    const clean = await run({ Lawliet: [early([m.passed('types'), notRun('lint')])] })
    eq([clean.result.status, clean.of('Loid').length], ['complete', 1], 'a check that did not run in the first attempt'); has(clean.result.review_degraded.join(), 'removes the auth check', 'degraded')
    for (const over of [{}, { intent_mismatch: 'removes the auth check' }]) has((await run({ Lawliet: [early([m.passed('types'), m.passed('lint')], over)] })).of('Loid')[1].prompt, 'removes the auth check', 'fix prompt')
  })
  await test('N3: an objection whose explanation disappears ends unverified, in his words', async () => {
    const replies = { Lawliet: [objecting([m.passed('types'), notRun('lint')])], 'Alphonse retry': [alph({ checks: [m.passed('lint')] })] }
    const { result, of } = await run(replies)
    eq([result.status, result.gap, of('Loid').length], ['unverified', 'objection', 1], 'status')
    has(result.reason, 'removes the auth check'); has(result.review_degraded.join(), 'removes the auth check', 'degraded')
    const missing = await run({ Lawliet: [objecting([m.passed('types'), m.toolMissing('lint')])] })
    eq([missing.result.gap, missing.of('Loid').length], ['tool_missing', 1], 'while it stands, the check is the reason')
  })
  await test('N3: after such an objection he reads the whole change again, not only the fix', async () => {
    const { of } = await run({ Lawliet: [objecting([m.passed('types'), notRun('lint')])], Alphonse: [alph(testsFailing)] })
    has(of('Lawliet')[1].prompt, 'full-2.diff', 'second review')
  })
  await test('N1: whoever did not validly review a fix reads the whole change next time', async () => {
    const bad = law([], { scope_id: 'bad' })
    const { result, of } = await run({ Lawliet: [law([err('a.ts', 1)]), bad], 'Lawliet again': [bad], 'Lens security': [lens(), null], Codex: [m.codexReply(), null], Alphonse: [alph({}), alph(testsFailing)] }, { panel: ['security'], codex: true })
    for (const who of ['Lawliet', 'Lens security', 'Codex']) { has(of(who)[1].prompt, 'fix-2.diff', `${who}, round 1`); has(of(who)[2].prompt, 'full-3.diff', `${who}, round 2`) }
    eq([result.status, result.rounds_used], ['complete', 2], 'status')
  })

  console.log('merging')
  const same = severity => m.finding(severity, 3, 'a.ts', 'no lock')
  await test('N4: the same words twice keep the worse severity, in any order and from any attempt', async () => {
    for (const replies of [{ Lawliet: [law([same('INFO'), same('ERROR')])] }, { Lawliet: [law([same('ERROR'), same('INFO')])] }, { Lawliet: [law([same('INFO')], { verdict: 'APPROVED', scope_id: 'bad' })], 'Lawliet again': [law([same('ERROR')])] }]) {
      const { result, of } = await run(replies)
      eq(result.rounds_used, 1, 'a fix round ran'); has(of('Loid')[1].prompt, 'ERROR a.ts:3 [lawliet] no lock', 'fix prompt')
    }
    const { result } = await run({ Loid: [m.loidReply(), m.loidReply()], Lawliet: [law([same('WARNING')]), law([same('ERROR')])] }, { profile: 'fast' })
    eq(result.open_findings.map(f => `${f.id} ${f.severity}`), ['B1 ERROR'], 'an open WARNING that comes back as an ERROR')
  })
  await test('N6: a finding that Lawliet shares is not Codex-only', async () => {
    const said = codex('BLOCKED', 'ERROR: a.ts:3: no lock')
    const { result } = await run({ Codex: [said, said], Lawliet: [law([]), law([same('ERROR')])], Loid: [m.loidReply(), m.loidReply()] }, { profile: 'fast', codex: true })
    eq([result.status, result.codex_only, result.open_findings.map(f => f.source)], ['capped', false, ['codex+lawliet']], 'status')
  })

  console.log('Codex')
  await test('Codex gets the probe diff and the workdir; the helper reads the intent itself', async () => {
    const { of } = await run({ Codex: [codex('BLOCKED', 'ERROR: src/x.ts:9: bug')] }, { codex: true, intent: 'Goal: SECRET-INTENT' })
    const [first, second] = of('Codex').map(c => c.prompt)
    has(first, `--workdir '${m.ROOT}' --state-file '/repo/.claude/orchestration.local.md' --diff-file '${m.ROOT}/.claude/agent-flow-diff/full-1.diff'\n`, 'command')
    lacks(first, 'SECRET-INTENT', 'the relay prompt'); lacks(first, '--re-review', 'first review')
    has(second, "fix-2.diff' --re-review", 're-review')
    has(second, 'BASH_MAX_TIMEOUT_MS', 'timeout guidance'); has(second, '`AGENT_FLOW_CODEX_TIMEOUT=<cap/1000 - 60>` immediately before `bash`', 'timeout guidance')
  })
  await test('markdown Codex findings block like Lawliet\'s, whatever the verdict line', async () => {
    const { result, of } = await run({ Codex: [codex('APPROVED', '- **WARNING**: `src/x.ts:9-12` — race')] }, { codex: true })
    eq(result.rounds_used, 1, 'a fix round ran'); has(of('Loid')[1].prompt, 'WARNING src/x.ts:9 [codex] race', 'fix prompt')
  })
  await test('a Codex review that did not work is degraded, and what it printed is mentioned', async () => {
    for (const [reply, want] of [
      [m.codexReply({ verdict: 'ADVISORY', raw: 'ERROR: src/x.ts:9: bug', skip_reason: 'timeout' }), 'timeout); it had printed 1 finding(s), see advisory'],
      [codex('UNPARSEABLE', 'ERROR: src/x.ts:9: bug'), 'unusable verdict'],
      [codex('BLOCKED', 'the locking is wrong'), 'the locking is wrong'],
      [codex('BLOCKED', 'INFO: src/x.ts:9: nit'), 'without a cited ERROR or WARNING'],
      [codex('BLOCKED', 'CRITICAL: src/x.ts: the locking is wrong'), 'without a usable citation'],
      [null, 'dispatch failed'],
      [m.codexReply({ codex_ran: false, verdict: '', raw: '', skip_reason: 'secret_suspected' }), 'looks like it contains a secret'],
    ]) {
      const { result } = await run({ Codex: [reply] }, { codex: true })
      eq(result.status, 'complete', want); has(result.review_degraded.join(), want, 'degraded'); lacks(JSON.stringify(result), '"raw"', 'result')
    }
    eq((await run({ Codex: [codex('UNPARSEABLE', 'ERROR: src/x.ts:9: bug')] }, { codex: true })).result.advisory.map(f => `${f.source} ${f.line}`), ['codex 9'], 'advisory')
  })
  await test('a repeated Codex-only finding stops early as capped, other findings do not', async () => {
    const same = () => codex('BLOCKED', 'ERROR: src/x.ts:9: bug')
    const { result, of } = await run({ Codex: [same(), same(), same()] }, { profile: 'thorough', codex: true })
    eq([result.status, result.codex_only, result.rounds_used, of('Loid').length], ['capped', true, 1, 2], 'early stop')
    const moving = await run({ Codex: [same(), codex('BLOCKED', 'ERROR: src/x.ts:70: other')] }, { profile: 'thorough', codex: true })
    eq([moving.result.status, moving.result.rounds_used], ['complete', 2], 'a different finding is worth a round')
  })
  await test('not codex_only while a check fails or Lawliet did not review', async () => {
    const same = () => codex('BLOCKED', 'ERROR: x.ts:9: a')
    const failing = await run({ Codex: [same(), same()], Alphonse: [alph(testsFailing), alph(testsFailing)] }, { profile: 'fast', codex: true })
    eq([failing.result.status, failing.result.codex_only], ['capped', false], 'failing check')
    const bad = law([], { scope_id: 'bad' })
    const unread = await run({ Codex: [same(), same()], Lawliet: [bad, bad], 'Lawliet again': [bad, bad] }, { profile: 'fast', codex: true })
    eq([unread.result.status, unread.result.codex_only], ['capped', false], 'no review')
  })
  await test('Codex requested but skipped by the profile is reported', async () => {
    const { result } = await run({}, { profile: 'fast', codex: false, codex_requested: true })
    has(result.review_degraded.join(), 'requested, not run (fast profile)', 'degraded')
  })
  await test('a reviewer that failed gets the whole change next time', async () => {
    const { of } = await run({ Lawliet: [law([err('a.ts', 1)])], Codex: [null] }, { codex: true })
    has(of('Codex')[1].prompt, 'full-2.diff', 'Codex scope'); has(of('Lawliet')[1].prompt, 'fix-2.diff', 'Lawliet scope')
  })

  console.log('findings by id, incomplete work')
  await test('a skipped, unlisted or half-answered finding stays open although nobody raises it again', async () => {
    const answer = (...statuses) => ctx => m.loidReply({ items: statuses.map(status => ({ id: ctx.ids[0], item: 'x', status })) })
    for (const loid of [answer('skipped'), answer(), answer('done', 'skipped')]) {
      const { result } = await run({ Loid: [m.loidReply(), loid], Lawliet: [law([err('a.ts', 3)])] }, { profile: 'fast' })
      eq([result.status, result.open_findings.map(f => f.id)], ['capped', ['B1']], 'status')
    }
  })
  await test('a fix round that changes no file closes nothing, not even a check that passes now', async () => {
    for (const replies of [{ Lawliet: [law([err('a.ts', 3)])] }, { Alphonse: [alph(testsFailing)] }]) {
      const { result, of } = await run({ ...replies, Loid: [m.loidReply(), idle] }, { profile: 'fast' })
      eq([result.status, result.open_findings.length], ['capped', 1], 'status'); has(result.reason, 'changed no file', 'reason')
      has(of('Lawliet')[1].prompt, 'full-1.diff', 'the re-review gets the whole change, not an empty diff')
    }
  })
  await test('P4: a fix round that changed nothing is not repeated', async () => {
    const { result, of, again } = await run({ Alphonse: [alph(testsFailing)], Loid: [m.loidReply(), idle] }, { profile: 'thorough' })
    eq([result.status, result.rounds_used, of('Loid').length], ['capped', 1, 2], 'status'); has(result.reason, 'round 1 changed no file'); has(result.reason, 'flaky')
    eq((await again({})).result.status, 'complete', 'the user can still grant a round')
  })
  await test('a miscopied tree after the checks does not turn no change into a fix', async () => {
    const slip = ctx => m.recheckReply(1, ctx.prompt, { tree: 'f'.repeat(40) })
    const { result } = await run({ Alphonse: [alph(testsFailing)], Loid: [m.loidReply(), idle], 'Probe after': [slip] }, { profile: 'fast' })
    eq([result.status, result.open_findings.length], ['capped', 1], 'status')
  })
  await test('N5: a file that the checks wrote is not a fix', async () => {
    const { result, of, again } = await run({ Alphonse: [writing(testsFailing)], Loid: [m.loidReply(), idle] }, { profile: 'fast' })
    eq([result.status, result.open_findings.length, result.tree], ['capped', 1, m.treeOf('1c1')], 'status'); has(result.reason, 'changed no file', 'reason')
    has(of('Lawliet')[1].prompt, 'fix-1c1.diff', 'the reviewers see the new file')
    eq((await again({ Loid: [idle] })).result.status, 'capped', 'nor is it one for a relaunch'); eq((await again({})).result.status, 'complete', 'an edit is')
  })
  await test('skipped plan items are reported, and drop out once done', async () => {
    const skipped = m.loidReply({ status: 'partial', items: [{ item: 'add docs', status: 'skipped', reason: 'later' }] })
    eq((await run({ Loid: [skipped] })).result.loid_incomplete, ['add docs — later'], 'incomplete')
    const done = ctx => m.loidReply({ items: [{ item: 'add docs', status: 'done' }, { id: ctx.ids[0], item: 'x', status: 'done' }] })
    eq((await run({ Loid: [skipped, done], Lawliet: [law([err('a.ts', 3)])] })).result.loid_incomplete, [], 'after it is done')
    eq((await run({}, { start_round: 1, prior_incomplete: ['Loid reported partial: no time', 'migrate — blocked'] })).result.loid_incomplete, ['migrate — blocked'], 'relaunch')
  })

  console.log('escalation and relaunch')
  const ESCALATION = '<escalation type="assumption-contradicted">A is false</escalation>'
  await test('an escalation returns at once with everything a relaunch needs', async () => {
    const { result, of } = await run({ Loid: [m.loidReply(), m.loidReply({ status: 'escalation', escalation: ESCALATION })], Lawliet: [law([err('a.ts', 3)])] })
    eq([result.status, result.rounds_used, result.open_findings.length, result.escalation], ['escalation', 1, 1, ESCALATION], 'status')
    eq([result.review_base, result.tree, of('Lawliet').length], [m.treeOf(0), m.treeOf(1), 1], 'base and tree')
  })
  await test('a filled-in escalation block counts under any status; an empty one shows the summary', async () => {
    const { result } = await run({ Loid: [m.loidReply({ escalation: ESCALATION })] })
    eq([result.status, result.escalation], ['escalation', ESCALATION], 'done with a block')
    eq((await run({ Loid: [m.loidReply({ escalation: 'none' })] })).result.status, 'complete', 'a filler is not a block')
    eq((await run({ Loid: [m.loidReply({ status: 'escalation', escalation: '', summary: 'A is false' })] })).result.escalation, 'A is false', 'empty block')
  })
  await test('a relaunch that reviews everything settles the notes about reviewers that never ran', async () => {
    const first = await run({ Loid: [m.loidReply({ status: 'escalation', escalation: ESCALATION })] }, { panel: ['tests'], codex: true })
    has(first.result.review_degraded.join(), 'tests — did not run (escalation)', 'first launch')
    const clean = await first.again({})
    eq([clean.result.status, clean.result.review_degraded], ['complete', []], 'relaunch')
    const lost = await first.again({ 'Lens tests': [null] })
    has(lost.result.review_degraded.join(), 'tests — did not run (escalation)', 'kept while the lens has not run'); lacks(lost.result.review_degraded.join(), 'lawliet', 'settled')
  })
  await test('a relaunch keeps the cap, the base and the earlier reports', async () => {
    const { result, of } = await run({ Lawliet: [law([err('a.ts', 3)])] }, {
      start_round: '2', review_base: 'abcdef1', prior_tree: m.treeOf(0), prior_findings: [{ severity: 'ERROR', file: 'z.ts', line: 5, issue: 'old one', source: 'lawliet' }],
      prior_degraded: ['round 0: security — lens failed'], panel: ['security'], prior_rejected: [{ round: 0, file: 'q.ts', line: 1, votes: [] }],
    })
    eq([result.status, result.rounds_used, of('Loid').length], ['capped', 2, 1], 'status')
    has(of('Loid')[0].prompt, 'ERROR z.ts:5 [lawliet] old one', 'prior finding'); has(of('Probe')[0].prompt, '--base abcdef1 ', 'base')
    has(result.review_degraded.join(), 'round 0: security', 'degraded'); eq(result.panel.rejected[0].file, 'q.ts', 'rejected')
  })
  await test('a prior WARNING stays a WARNING', async () => {
    const { of } = await run({}, { start_round: 1, prior_findings: [warn('z.ts', 5)], prior_tree: m.treeOf(0) })
    has(of('Loid')[0].prompt, 'WARNING z.ts:5', 'fix prompt')
  })
  await test('rounds_used counts only rounds that began', async () => {
    eq((await run({ 'Probe start': [null] }, { start_round: 2, extra_round: true })).result.rounds_used, 2, 'the first probe failed')
  })
  await test('the extra round is a fix round with its own number, and runs once', async () => {
    const bad = () => law([err('a.ts', 3)])
    const first = await run({ Lawliet: [bad(), bad()] }, { profile: 'fast' })
    const { result, of, calls } = await first.again({ Lawliet: [bad()] })
    eq([result.status, result.rounds_used, of('Loid').length], ['capped', 2, 1], 'status')
    has(of('Loid')[0].prompt, 'Review-fix round 2. The task is already implemented.', 'prompt'); lacks(of('Loid')[0].prompt, 'Implement this task', 'prompt'); lacks(of('Loid')[0].prompt, '## Plan', 'prompt')
    eq(calls.find(c => c.who === 'Loid').options.label, 'Loid: fix round 2', 'label')
    eq((await first.again({})).result.status, 'complete', 'a real fix completes')
  })
  await test('FE3: a relaunch cannot close a finding without a change since the last review', async () => {
    const first = await run({ Codex: [codex('BLOCKED', 'ERROR: a.ts:3: sql injection'), codex('BLOCKED', 'ERROR: a.ts:3: sql injection')] }, { profile: 'fast', codex: true })
    eq(first.result.status, 'capped', 'first launch')
    const timeout = { Codex: [m.codexReply({ verdict: 'ADVISORY', raw: '', skip_reason: 'timeout' })] }
    const { result } = await first.again({ ...timeout, Loid: [idle] })
    eq([result.status, result.open_findings.map(f => f.line)], ['capped', [3]], 'nothing changed')
    first.world.version++  // the user fixed it by hand before the relaunch
    const told = await first.again({ ...timeout, Loid: [idle] })
    eq(told.result.status, 'complete', 'with prior_tree the edit counts'); has(told.of('Probe')[0].prompt, `--fix-base ${first.result.tree}`, 'probe')
  })
  await test('findings from an earlier launch need prior_tree, or the run stops before Loid', async () => {
    const first = await run({ Lawliet: [law([err('a.ts', 3)]), law([err('a.ts', 3)])] }, { profile: 'fast' })
    for (const prior_findings of [first.result.open_findings, 'ERROR a.ts:3 bug']) {
      const { result, calls } = await first.again({}, { prior_findings }, { withTree: false })
      eq([result.status, calls.map(c => c.who), result.tree, result.open_findings.length, result.rounds_used], ['blocked', ['Probe start'], '', 1, 1], 'status'); has(result.reason, 'prior_tree is missing')
    }
    eq((await run({}, { prior_findings: [] })).result.status, 'complete', 'a start after a crash has no findings')
    const noGit = { 'Probe start': [m.noGitReply()], Probe: [m.noGitReply()] }
    eq((await run(noGit, { start_round: 1, prior_findings: [err('a.ts', 3)] })).result.status, 'complete', 'outside git there is no tree to pass')
  })
  await test('a file nobody reviews that changed in the first launch is still a caveat after a relaunch', async () => {
    // The world: .env had the id ee00 when the run began, and the first launch changed it.
    let env = m.hex('ee', 0)
    const probe = ctx => {
      const since = (ctx.prompt.match(/--withheld-base (\S+)/) || [])[1]
      return m.probeReply(ctx.v, ctx.prompt, { withheld_id: env, withheld_secrets: since && since !== env ? 1 : 0 })
    }
    const first = await run({ 'Probe start': [probe], Loid: [() => { env = m.hex('ee', 1); return m.loidReply({ status: 'escalation', escalation: ESCALATION }) }] })
    eq(first.result.withheld_id, m.hex('ee', 0), 'the id from the start of the run')
    const second = await first.again({ 'Probe start': [probe], Probe: [probe] })
    has(second.result.caveats.join(), 'secret-like names were not reviewed', 'caveats'); eq(second.result.withheld_id, m.hex('ee', 0), 'kept for a third launch')
  })
  await test('text prior_findings are tracked too; a relaunch without review_base reviews from the merge base', async () => {
    const note = 'base is HEAD: no remote branch'
    const { of, result } = await run({ 'Probe start': [ctx => m.probeReply(ctx.v, ctx.prompt, { notes: [note] })], Loid: [m.loidReply()] }, { start_round: 2, prior_findings: 'ERROR a.ts:3 bug', prior_tree: m.treeOf(0) })
    has(of('Loid')[0].prompt, 'ERROR a.ts:3 bug', 'prompt'); has(of('Probe')[0].prompt, `--base ${m.MERGE_BASE}`, 'base'); has(result.caveats.join(), note, 'caveats')
    eq(result.open_findings[0].issue, 'ERROR a.ts:3 bug', 'unlisted text finding stays open')
  })
  await test('bad arguments are refused before any agent runs', async () => {
    for (const bad of [null, { intent: ' ' }, { profile: 'turbo' }, { panel: ['speed'] }, { codex: 'false' }, { codex: true, state_file: 'state.md' }, { prior_tree: 'HEAD' }]) {
      const { result, calls } = await run({}, bad)
      eq([result.status, calls.length], ['blocked', 0], JSON.stringify(bad))
      if (!result.reason) throw new Error('no reason')
    }
  })

  console.log('panel')
  const PANEL2 = { panel: ['correctness', 'security'] }
  await test('lenses and votes run as Panelist without preambles or a spoiled id', async () => {
    const { result, calls } = await run({ 'Lens correctness': [lens(err('a.ts', 3))] }, { ...PANEL2, preambles: 'PREAMBLE' })
    const panel = calls.filter(c => /^(Lens|Vote)/.test(c.who))
    eq(panel.map(c => c.who), ['Lens correctness', 'Lens security', 'Vote lawliet', 'Vote security', 'Lens correctness', 'Lens security'], 'dispatches; the author does not vote')
    for (const c of panel) { eq(c.options.agentType, 'agent-flow:Panelist', c.who); lacks(c.prompt, 'PREAMBLE', c.who); for (const id of Object.values(m.idsOf(1, false))) lacks(c.prompt, id, c.who) }
    has(calls.find(c => c.who === 'Lawliet').prompt, 'PREAMBLE', 'Lawliet'); eq([result.status, result.rounds_used], ['complete', 1], 'status')
  })
  await test('a majority drops a finding, and the votes are reported', async () => {
    const { result } = await run({ 'Lens security': [lens(err('b.ts', 7))], 'Vote lawliet': [ballot({ F1: 'REJECT' })], 'Vote correctness': [ballot({ F1: 'REJECT' })] }, PANEL2)
    eq([result.status, result.rounds_used, result.panel.rejected[0].votes.length], ['complete', 0, 2], 'status'); has(result.panel.rejected[0].rule, '2 of 2 reject', 'rule')
  })
  await test('half the votes drop a WARNING but not an ERROR; MODIFY notes reach Loid', async () => {
    const { result, of } = await run({
      'Lens correctness': [lens(err('a.ts', 1), warn('c.ts', 2))],
      'Vote lawliet': [ballot({ F1: 'MODIFY', F2: 'ACCEPT' })], 'Vote security': [ballot({ F1: 'REJECT', F2: 'REJECT' })],
    }, PANEL2)
    has(of('Loid')[1].prompt, 'a.ts:1', 'fix prompt'); has(of('Loid')[1].prompt, 'panel notes', 'fix prompt'); lacks(of('Loid')[1].prompt, 'c.ts:2', 'fix prompt')
    eq(result.panel.rejected.map(r => r.file), ['c.ts'], 'rejected')
  })
  await test('a failed voter, a skipped id or a contradictory ballot does not help to drop a finding', async () => {
    const contradicts = ctx => ({ ...ctx.scope, votes: ['REJECT', 'ACCEPT'].map(vote => ({ id: 'F1', vote, reason: 'x' })) })
    for (const [other, lost] of [[null, true], [ballot({}), true], [ctx => ({ ...ballot({ F1: 'REJECT' })(ctx), end_id: 'bad' }), true], [contradicts, false]]) {
      const { result } = await run({ 'Lens correctness': [lens(err('a.ts', 3))], 'Vote lawliet': [other], 'Vote security': [ballot({ F1: 'REJECT' })] }, PANEL2)
      eq([result.rounds_used, result.panel.rejected.length], [1, 0], 'one of two votes is not a majority'); eq(result.review_degraded.join().includes('lawliet'), lost, 'degraded')
    }
  })
  await test('a second author does not make a finding easier to drop', async () => {
    const { result, of } = await run({
      Lawliet: [law([err('./a.ts', 3)])], 'Lens correctness': [lens(warn('a.ts', 3))], 'Vote security': [ballot({ F1: 'REJECT' })],
    }, PANEL2)
    has(of('Vote security')[0].prompt, 'F1 ERROR a.ts:3 [raised by lawliet, correctness]', 'one merged candidate'); eq([result.rounds_used, result.panel.rejected.length], [1, 0], 'kept')
  })
  await test('votes are cast on the whole change, also in a fix round', async () => {
    const unread = law([err('b.ts', 2)], { scope_id: 'bad' })
    const { of } = await run({ Lawliet: [law([err('a.ts', 1)]), unread], 'Lawliet again': [unread] }, { panel: ['security'] })
    eq(of('Vote security').map(c => /full-\d|fix-\d/.exec(c.prompt)[0]), ['full-1', 'full-2'], 'diffs')
  })
  await test('a lost lens, another diff, or an uncited rejection is degraded', async () => {
    for (const reply of [null, ctx => m.panelReply({ ...ctx.scope, scope_id: m.hex('ff', 1) }), ctx => m.panelReply({ ...ctx.scope, end_id: '' }), ctx => m.panelReply(ctx.scope, { verdict: 'NEEDS_CHANGES', summary: 'meh' })]) {
      const { result } = await run({ 'Lens security': [reply] }, PANEL2)
      eq(result.status, 'complete', 'status'); has(result.review_degraded.join(), 'round 0: security', 'degraded')
    }
  })
  await test('Codex findings go to the vote', async () => {
    const reject = ballot({ F1: 'REJECT' })
    const { result } = await run({ Codex: [codex('NEEDS_CHANGES', 'WARNING: src/x.ts:9: risk')], 'Vote lawliet': [reject], 'Vote correctness': [reject] }, { ...PANEL2, codex: true })
    eq([result.status, result.rounds_used], ['complete', 0], 'status')
  })

  console.log('script rules')
  await test('the script avoids what the workflow runtime forbids, and long texts are cut', async () => {
    for (const banned of [/Date\.now/, /Math\.random/, /new Date\(\s*\)/, /\bimport\s*\(/, /\brequire\s*\(/]) if (banned.test(SRC)) throw new Error(`uses ${banned}`)
    if (!SRC.startsWith('export const meta = {')) throw new Error('meta is not the first statement')
    const meta = SRC.slice('export const meta = '.length, SRC.indexOf('\n}\n') + 2)
    if (/[`$]|\.\.\./.test(meta)) throw new Error('meta is not a pure literal')
    const { calls } = await run({ Lawliet: [law([err('a.ts', 1)])] }, { codex: true, panel: ['tests'] })
    const bare = s => JSON.stringify(s, (k, v) => (k === 'description' ? undefined : v))
    for (const c of calls) if (/^(Probe|Codex)/.test(c.who)) eq(c.options.model, 'sonnet', `${c.who} only relays output`)
    for (const c of calls) if (c.options.schema && bare(c.options.schema).length > 4096) throw new Error(`${c.who} schema exceeds 4096 characters`)
    const { result } = await run({ Loid: [m.loidReply({ summary: 'x'.repeat(50000) })] })
    if (JSON.stringify(result).length > 8000) throw new Error('result not capped')
  })
}

// ---------- tables ----------
// Validation looks at one field at a time, so a table covers it better than scenarios.
function same(what, got, want) { eq(got, want, what) }
async function tables() {
  console.log('input validation and formats')
  const f = m.pureFunctions(SRC, ['parseCodex', 'judgeCodex', 'probeProblem', 'argumentProblem', 'judgeCheck', 'cap'])
  const rejects = (what, problem, mention = '') => same(`${what} is refused`, typeof problem === 'string' && problem !== '' && problem.includes(mention), true)

  await test('launch arguments', () => {
    const good = m.launch({ codex: true, codex_requested: true, panel: ['tests'], review_base: 'abcdef1', withheld_id: 'abcdef1', prior_tree: 'abcdef1', start_round: '2', extra_round: false })
    for (const over of [{}, { profile: undefined }, { panel: null }, { panel: [] }, { start_round: '' }, { start_round: 0 }, { review_base: '' }, { prior_tree: '' }, { prior_tree: undefined }, { workdir: '' }, { workdir: undefined }, { codex: false, state_file: '' }, { codex: undefined }, { extra_round: undefined }]) same(`arguments ${JSON.stringify(over)}`, f.argumentProblem({ ...good, ...over }), '')
    const bad = { intent: ['', ' ', undefined, 7], profile: ['', 'turbo', 'toString'], panel: ['tests', ['tests', 'speed'], ['toString']], start_round: [-1, 1.5, 'x', '2x', 1000, true], extra_round: ['true', 1], codex: ['false', 'true', 1], codex_requested: ['yes'], review_base: ['HEAD', 'abc', 'ABCDEF1', 'abcdef1;id', 5], prior_tree: ['HEAD', '$(id)'], withheld_id: ['x', '$(id)'], plugin_root: [undefined, '', 'x', '/a\nb', 7], workdir: ['x', '/a\u0000', '/a\u007f', 7], state_file: [undefined, 'x'] }
    for (const [name, values] of Object.entries(bad)) for (const v of values) rejects(`argument ${name} = ${JSON.stringify(v)}`, f.argumentProblem({ ...good, [name]: v }))
  })
  await test('probe replies', () => {
    const fix = `--base ${m.treeOf(0)} --fix-base ${m.treeOf(0)}`
    const asked = { base: m.treeOf(0), fixBase: m.treeOf(0) }
    const good = m.probeReply(1, fix)
    same('complete replies', [f.probeProblem(good, asked), f.probeProblem({ ...good, changed_count: 0 }, asked), f.probeProblem(m.probeReply(1), {}), f.probeProblem(m.noGitReply(), asked)], ['', '', '', ''])
    rejects('no reply', f.probeProblem(null)); rejects('ok: false', f.probeProblem({ ...good, ok: false }, asked)); rejects('an error', f.probeProblem({ ...good, ok: false, error: 'E42' }, asked), 'E42'); rejects('an error under ok: true', f.probeProblem({ ...good, error: 'E42' }, asked), 'E42')
    for (const field of ['root', 'root_id', 'tree', 'base', 'reviewed_id', 'scope_id', 'end_id', 'diff_path', 'files_path', 'changed_count', 'configured', 'fix_scope_id', 'fix_end_id', 'fix_diff_path']) {
      for (const v of [undefined, '', 'x']) rejects(`${field} = ${JSON.stringify(v)}`, f.probeProblem({ ...good, [field]: v }, asked))
    }
    rejects('another base', f.probeProblem({ ...good, base: m.treeOf(7) }, asked), 'measured the change from')
    same('a shortened base', f.probeProblem(good, { base: m.treeOf(0).slice(0, 12) }), '')
    for (const gate of Object.keys(m.ALL)) rejects(`no configured.${gate}`, f.probeProblem({ ...good, configured: { ...m.ALL, [gate]: undefined } }, asked))
  })
  await test('single checks', () => {
    same('cut texts', [f.cap('abc', 3), f.cap('abcd', 3), f.cap(null, 3)], ['abc', 'abc… [cut]', ''])
    for (const [check, configured, state, reason] of [
      [m.passed('tests', { tests_run: 1 }), true, 'pass', ''], [m.passed('tests', { tests_run: -1 }), true, 'none', 'no test ran'],
      [m.passed('tests', { tests_run: undefined }), true, 'pass', 'test count not reported'], [m.passed('build', { tests_run: 0 }), true, 'pass', ''],
      [m.failedCheck('lint'), true, 'fail', 'lint broke'], [{ gate: 'lint', status: 'failed' }, true, 'fail', 'reported as failed'],
      [m.notConfigured('lint'), true, 'skip', 'reported as not configured, but the project seems to configure it'], [m.notConfigured('lint'), false, 'skip', ''],
      [m.toolMissing('lint'), true, 'missing', 'not found'], [{ gate: 'lint', status: 'tool_missing', command: 'ruff' }, true, 'missing', 'ruff'], [{ gate: 'lint', status: 'tool_missing' }, true, 'missing', 'tool not installed'],
      [m.envBlocked('build'), true, 'env', 'needs python 3.12'], [{ gate: 'lint' }, true, 'none', 'not run (no status)'],
    ]) same(`check ${JSON.stringify(check)}`, f.judgeCheck(check, configured), { state, reason })
  })
  await test('Codex findings: every spelling gives the same finding', () => {
    // finding = [bullet] severity file ":" line [range or column] separator issue
    const bullets = ['', '- ', '* ', '  - ', '1. ']
    const marks = [s => `${s}:`, s => `**${s}**:`, s => `**${s}:**`, s => `\`${s}\`:`, s => `[${s}]`, s => `${s} —`, s => `${s[0]}${s.slice(1).toLowerCase()}:`]
    const files = ['src/a.ts', 'a b/ü_x.py', '__init__.py', './x.js', 'errorHandler.ts', 'error-handler.ts', '[id]/page.tsx', '(group)/page.tsx']
    const places = [(p, l) => `${p}:${l}`, (p, l) => `\`${p}:${l}\``, (p, l) => `**${p}:${l}**`, (p, l) => `\`${p}\`:${l}`, (p, l) => `${p}:${l}-${l + 3}`, (p, l) => `${p}:${l}:7`, (p, l) => `${p}:L${l}`]
    const issues = ['null deref', '錯誤', '`x` is **not** checked: see b.ts:3', '42 is returned']
    for (const b of bullets) for (const s of ['ERROR', 'WARNING', 'INFO']) for (const mark of marks) for (const file of files) for (const place of places) for (const sep of [': ', ' — ', ' - ']) for (const issue of issues) {
      const line = `${b}${mark(s)} ${place(file, 128)}${sep}${issue}`
      same(`"${line}"`, f.parseCodex(`BLOCKED\n${line}`), { findings: [{ severity: s, file, line: 128, issue, source: 'codex' }], unparsed: [] })
    }
  })
  await test('Codex lines outside the format: prose is ignored, a lost severity is reported', () => {
    for (const line of ['APPROVED', 'Errors were handled', 'errorHandler.ts:5: renamed', 'error-handler.ts:42: the name is fine', '- warning-banner.tsx:10: ok', 'info-panel.ts:3: x', 'information.md:3: fine', 'see src/a.ts:3: fine', '```', 'No ERROR: found']) same(`"${line}"`, f.parseCodex(line), { findings: [], unparsed: [] })
    for (const line of ['ERROR: src/a.ts:10-12', 'ERROR: src/a.ts:10:7', 'ERROR: src/a.ts:10', 'ERROR: no citation', 'Error: no citation', '- **WARNING** src/a.ts: no line', '| ERROR | x |', 'ERROR src/a.ts:3: no separator', 'CRITICAL: src/a.ts:3: leak', 'src/a.ts:3: ERROR: reversed']) same(`"${line}"`, f.parseCodex(line), { findings: [], unparsed: [line] })
  })
  await test('marks around a citation are not part of the file name', () => {
    for (const line of ['ERROR: (src/a.ts:3): leak', 'ERROR: [src/a.ts:3] leak', '[ERROR]: [src/a.ts:3]: leak']) same(line, f.parseCodex(line).findings.map(x => `${x.file}:${x.line} ${x.issue}`), ['src/a.ts:3 leak'])
  })
  await test('hostile Codex output is parsed in bounded time', () => {
    const t = process.hrtime.bigint()
    for (const c of ['*', '`', '(', ':', ' ', '- ', 'a:', '1']) for (const head of ['', 'ERROR', 'ERROR: a', 'ERROR: a:1']) f.parseCodex(head + c.repeat(60000))
    const ms = Number((process.hrtime.bigint() - t) / 1000000n)
    if (ms > 2000) throw new Error(`took ${ms} ms`)
  })
  await test('Codex verdicts', () => {
    for (const verdict of ['APPROVED', 'NEEDS_CHANGES', 'BLOCKED']) same(`verdict ${verdict}`, f.judgeCodex({ codex_ran: true, verdict, raw: `${verdict}\nWARNING: a:1: x` }).ok, true)
    for (const verdict of ['', 'approved', 'NOT APPROVED', 'APPROVED.', 'UNPARSEABLE', 'ADVISORY', undefined]) same(`verdict ${verdict}`, f.judgeCodex({ codex_ran: true, verdict, raw: '' }).ok, false)
  })
}

// The real probe and Codex helper must print what the workflow reads. codex is a stub.
async function scripts() {
  console.log('output of the real scripts')
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agent-flow-formats-'))
  try {
    const repo = path.join(dir, 're po')
    const bin = path.join(dir, 'bin')
    fs.mkdirSync(repo); fs.mkdirSync(bin)
    const git = (...a) => spawnSync('git', ['-C', repo, '-c', 'user.email=t@t', '-c', 'user.name=t', ...a])
    git('init', '-q'); fs.writeFileSync(path.join(repo, 'a.txt'), 'one\n'); git('add', '-A'); git('commit', '-qm', 'i')
    const odd = 'quote" back\\slash\tü.txt'
    fs.writeFileSync(path.join(repo, odd), 'x\n')
    const runProbe = (...flags) => JSON.parse(spawnSync('bash', [path.join(__dirname, 'workdir-probe.sh'), '--workdir', repo, ...flags], { encoding: 'utf8' }).stdout)
    const head = spawnSync('git', ['-C', repo, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).stdout.trim()
    let probe = null
    await test('the probe prints every field the workflow reads', () => {
      probe = runProbe('--base', head, '--fix-base', head)
      const isId = v => /^[0-9a-f]{40,64}$/.test(v)
      const isPath = v => typeof v === 'string' && v.startsWith('/')
      const isCount = v => Number.isInteger(v) && v >= 0
      const grammar = {
        root: isPath, root_id: v => /^\d+:\d+$/.test(v), git: v => v === true, tree: isId, base: isId, changed_count: v => v === 1, files_path: isPath, reviewed_id: isId,
        diff_path: isPath, scope_id: isId, end_id: isId, fix_diff_path: isPath, fix_scope_id: isId, fix_end_id: isId,
        withheld_secrets: isCount, withheld_id: v => v === '' || isId(v), unreadable: Array.isArray, notes: Array.isArray,
        configured: v => Object.keys(v).join() === 'tests,types,lint,build' && Object.values(v).every(x => typeof x === 'boolean'),
      }
      for (const k of Object.keys(grammar)) if (!grammar[k](probe[k])) throw new Error(`${k} is ${JSON.stringify(probe[k])}`)
      same('the workflow accepts it', f2.probeProblem({ ok: true, ...probe }, { base: probe.base, fixBase: probe.base }), '')
      for (const [file, first, last] of [[probe.diff_path, probe.scope_id, probe.end_id], [probe.fix_diff_path, probe.fix_scope_id, probe.fix_end_id]]) {
        const lines = fs.readFileSync(file, 'utf8').trimEnd().split('\n')
        same('first and last line', [lines[0], lines[lines.length - 1]], [`# scope_id: ${first}`, `# end_id: ${last}`])
      }
    })
    await test('the Codex helper turns the first line into a verdict', () => {
      fs.writeFileSync(path.join(bin, 'codex'), '#!/bin/bash\nwhile [[ $# -gt 0 ]]; do [[ "$1" == --output-last-message ]] && out="$2"; shift; done\ncat >/dev/null\nprintf "%s\\n" "$STUB_VERDICT" > "$out"\n', { mode: 0o755 })
      fs.writeFileSync(path.join(dir, 'state.md'), '---\ntask: "t"\ncodex:\n  available: true\n---\n')
      const verdicts = { APPROVED: 'APPROVED', '\n\nBLOCKED': 'BLOCKED', '**NEEDS_CHANGES**': 'NEEDS_CHANGES', 'Verdict: BLOCKED': 'BLOCKED', 'APPROVED\r': 'APPROVED', 'NOT APPROVED': 'UNPARSEABLE', 'APPROVED with nits': 'UNPARSEABLE', approved: 'UNPARSEABLE', 'BLOCKED APPROVED': 'UNPARSEABLE', '': 'UNPARSEABLE' }
      for (const [line, want] of Object.entries(verdicts)) {
        const out = spawnSync('bash', [path.join(__dirname, 'dispatch-codex-review.sh'), '--workdir', repo, '--state-file', path.join(dir, 'state.md'), '--diff-file', probe.diff_path],
          { encoding: 'utf8', env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, STUB_VERDICT: line, CODEX_HOME: dir, TMPDIR: dir } })
        same(`verdict line ${JSON.stringify(line)}`, (out.stdout.match(/^codex_verdict: (.*)$/m) || [])[1], want)
      }
    })
  } finally { fs.rmSync(dir, { recursive: true, force: true }) }
}
const f2 = m.pureFunctions(SRC, ['probeProblem'])

;(async () => {
  await scenarios()
  await tables()
  await scripts()
  console.log(failed ? `✗ ${failed} of ${count} test(s) failed` : `✓ All ${count} tests passed`)
  process.exit(failed ? 1 : 0)
})()
