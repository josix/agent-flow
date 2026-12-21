#!/usr/bin/env node
// State-machine check for workflows/implement-review-verify.js.
//
// Runs the real workflow script on a mock runtime. Every agent dispatch is a choice
// point: the explorer replays the script once per combination of role outcomes, so it
// covers every path of the configured model rather than a sample.
//   1. one round:   every outcome of every role, combined
//   2. many rounds: a reduced set of outcomes per role, composed until the script ends;
//                   a round that starts in an already explored state is cut off
//   3. relaunches:  the orchestrator starts the workflow again with what the last launch returned
// The mock knows what each outcome is really worth. From those facts alone, expectation()
// works out what the documents require, and the script's answer is compared with it. It must
// not use anything the script computed; a wrong rule written into both would go unseen.
//
// A fresh re-review pass (kinds Fresh, FreshAgain, FreshVote, FreshProbe, FreshProbe2) follows a round with nothing open and complete
// evidence; expectation() has its own table of the passes each profile needs.
//
// To add an outcome: add an entry to OUTCOMES[role] with the agent's reply and its facts,
// then name it in the models that should try it (names(role) takes all of them). To add a
// rule: extend expectation() from the documents, then add a bug to SEEDED that breaks it.
//
//   node scripts/model-check-workflow.js              check and seeded bugs
//   node scripts/model-check-workflow.js --full       adds two kinds of run that are slow and
//                   repeat rules the default covers separately: every check outcome combined
//                   with Codex outcomes, and the thorough profile (one more round)
//   node scripts/model-check-workflow.js --source F   check another copy of the script
//
// Exits 1 with the shortest counterexample (fewest unhealthy outcomes).
'use strict'
const fs = require('fs')
const os = require('os')
const path = require('path')
const { Worker, isMainThread, parentPort, workerData } = require('worker_threads')

const WORKFLOW = path.join(__dirname, '..', 'workflows', 'implement-review-verify.js')
const STATUSES = ['complete', 'capped', 'unverified', 'escalation', 'blocked']
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor

function compile(source) {
  return new AsyncFunction('agent', 'parallel', 'phase', 'log', 'args', source.replace(/^export const meta/m, 'const meta'))
}
const parallel = thunks => Promise.all(thunks.map(t => t().catch(() => null)))
// The decision functions of the script, for tests that need no runtime.
function pureFunctions(source, names) {
  const block = source.match(/\/\/ <pure>[^\n]*\n([\s\S]*?)\/\/ <\/pure>/)
  if (!block) throw new Error('the script has no <pure> block')
  return new Function(`${block[1]}\nreturn { ${names.join(', ')} }`)()
}

// ---------- the mock world ----------
const ROOT = '/work/target repo'
const ROOT_ID = '1:42'
// The content of the directory is a state: '2' after two edits, '2c1' when the checks have also
// written a file that the review doesn't list. Edits change reviewed files, written files don't.
const stateOf = (version, written = 0) => (written ? `${version}c${written}` : String(version))
const versionOf = state => Number(String(state).split('c')[0])
const hex = (kind, n) => `${kind}${String(n).padStart(2, '0')}`.padEnd(40, '0')
const treeOf = v => hex('aa', v)
const reviewedOf = v => hex('bb', v)
const ALL = { tests: true, types: true, lint: true, build: true }
const MERGE_BASE = hex('ab', 0)
const idsOf = (v, fixOnly) => (fixOnly ? { scope_id: hex('dd', v), end_id: hex('de', v) } : { scope_id: hex('cc', v), end_id: hex('ce', v) })

// What the probe prints for state v, given the flags in its prompt.
function probeReply(v, prompt = '', over = {}) {
  const flag = name => (prompt.match(new RegExp(`--${name} (\\S+)`)) || [])[1] || ''
  const base = flag('base') || MERGE_BASE
  const fixBase = flag('fix-base')
  const fix = idsOf(v, true)
  return {
    ok: true, root: ROOT, root_id: ROOT_ID, git: true, tree: treeOf(v), base, changed_count: treeOf(v) === base ? 0 : 1,
    files_path: `${ROOT}/.claude/agent-flow-diff/${v}.files`, reviewed_id: reviewedOf(v),
    diff_path: `${ROOT}/.claude/agent-flow-diff/full-${v}.diff`, ...idsOf(v, false),
    fix_diff_path: fixBase ? `${ROOT}/.claude/agent-flow-diff/fix-${v}.diff` : '', fix_scope_id: fixBase ? fix.scope_id : '', fix_end_id: fixBase ? fix.end_id : '',
    fix_changed_count: !fixBase || treeOf(v) === fixBase ? 0 : 1,  // printed, but not read by the workflow
    withheld_secrets: 0, withheld_id: hex('ee', 0), unreadable: [], notes: [], configured: ALL, ...over,
  }
}
// What `--reviewed <files of an earlier probe>` prints in state v.
function recheckReply(v, prompt, over = {}) {
  const then = (prompt.match(/agent-flow-diff\/(\w+)\.files/) || [])[1]
  return { ok: true, root: ROOT, root_id: ROOT_ID, tree: treeOf(v), reviewed_id: reviewedOf(versionOf(then) === versionOf(v) ? then : v), ...over }
}
const noGitReply = () => probeReply(0, '', { git: false, tree: '', base: '', changed_count: 0, files_path: '', reviewed_id: '', diff_path: '', scope_id: '', end_id: '', withheld_id: '' })
function target(v, over = {}) {
  return { root: ROOT, root_id: ROOT_ID, reviewed_before: reviewedOf(v), reviewed_after: reviewedOf(v), ...over }
}
const passed = (gate, over = {}) => ({ gate, status: 'passed', command: `run ${gate}`, exit_code: 0, evidence: 'ok', ...(gate === 'tests' ? { tests_run: 3 } : {}), ...over })
const failedCheck = gate => ({ gate, status: 'failed', command: `run ${gate}`, exit_code: 1, evidence: `${gate} broke` })
const covered = gate => ({ gate, status: 'covered', evidence: '' })
const finding = (severity, line, file = 'src/a.ts', issue = `${severity} at ${line}`) => ({ severity, file, line, issue })
const loidReply = (over = {}) => ({ status: 'done', root: ROOT, items: [], files: ['src/a.ts'], verification: 'ok', summary: 'did it', ...over })
// ids: { scope_id, end_id } of the diff the reviewer was given
const lawlietReply = (v, ids, over = {}) => ({ verdict: 'APPROVED', findings: [], ...ids, target: target(v), checks: [passed('types'), passed('lint'), covered('tests'), covered('build')], failures: [], summary: 'fine', ...over })
const alphonseReply = (v, over = {}) => ({ overall: 'VERIFIED', target: target(v), checks: [passed('tests'), passed('build'), covered('types'), covered('lint')], failures: [], ...over })
const panelReply = (ids, over = {}) => ({ ...ids, verdict: 'APPROVED', findings: [], summary: 'fine', ...over })
const codexReply = (over = {}) => ({ codex_ran: true, verdict: 'APPROVED', raw: 'APPROVED', ...over })

// ---------- outcomes ----------
// Each outcome is { reply(ctx), ...facts }. Facts are what is true in the mock world:
//   gates    what the report is really worth per gate, one of the states in SEVERITY
//   raises   [severity, line, text] findings; open: true = an uncited blocking objection
//   held     an uncited objection that one of his own checks accounts for
//   unclear  that check ran without a valid target, so he is asked once more
//   unusable an answer of the probe after the checks that proves nothing
//   slip     one process mistake that a second attempt can repair
//   lost     the reviewer's work doesn't count and must be reported as degraded
//   edits    reviewed files change; writes: a check leaves a new file behind
//   skips    Loid leaves the findings he was given
//   ends     the status the launch must end with
// Alphonse reports on tests (first) and build (second), Lawliet on lint and types, and the
// retry on whatever it was asked for.
const SEVERITY = ['fail', 'old', 'env', 'missing', 'none', 'pass', 'skip']  // worst first
const isBad = state => SEVERITY.indexOf(state) < SEVERITY.indexOf('none')
const WRONG = { root: '/somewhere/else', root_id: '1:7' }
const envBlocked = (gate, over = {}) => ({ gate, status: 'env_blocked', command: 'run', exit_code: 1, evidence: '', env_signature: 'needs python 3.12', ...over })
const toolMissing = gate => ({ gate, status: 'tool_missing', command: 'run', exit_code: 127, evidence: 'not found' })
const notRun = gate => ({ gate, status: 'not_run', evidence: '' })
const notConfigured = gate => ({ gate, status: 'not_configured', evidence: '' })
// A gate the reporter doesn't own: lint for Alphonse, tests for Lawliet.
const foreignGate = gates => ['lint', 'tests', 'types', 'build'].find(g => !gates.includes(g))
const REPORTS = (() => {
  // first: what the reporter's first gate is worth; make(gate): its checks. The other gates pass.
  const entry = (first, make, { overall = 'VERIFIED', failures = [], target: where, worthless = false, rest = 'pass', foreign, ...flags } = {}) => ({
    ...flags, where, worthless,
    states: gates => Object.fromEntries(gates.map((g, i) => [g, worthless ? 'none' : i === 0 ? first : rest]).concat(foreign ? [[foreignGate(gates), foreign[0]]] : [])),
    body: gates => ({
      overall,
      checks: gates.flatMap((g, i) => (i === 0 ? make(g) : passed(g))).concat(foreign ? foreign[1](foreignGate(gates)) : []),
      failures: failures.map((preexisting, i) => ({ gate: gates[0], issue: `f${i}.ts:1 broke`, preexisting })),
    }),
  })
  const good = gate => passed(gate)
  return {
    ok: entry('pass', good),
    okWrites: entry('pass', good, { writes: true }),
    failWrites: entry('fail', failedCheck, { overall: 'FAILED', failures: [false], writes: true }),
    fail: entry('fail', failedCheck, { overall: 'FAILED', failures: [false] }),
    failNoList: entry('fail', failedCheck, { overall: 'FAILED' }),
    nonzeroPassed: entry('fail', g => passed(g, { exit_code: 2 })),
    failVerified: entry('fail', good, { failures: [false] }),
    oldFailure: entry('old', failedCheck, { overall: 'FAILED', failures: [true] }),
    mixedFailure: entry('fail', failedCheck, { overall: 'FAILED', failures: [true, false] }),
    env: entry('env', g => envBlocked(g), { overall: 'ENVIRONMENT_BLOCKED' }),
    envNoSignature: entry('none', g => envBlocked(g, { env_signature: undefined }), { overall: 'ENVIRONMENT_BLOCKED' }),
    envNoCommand: entry('none', g => envBlocked(g, { command: ' ' }), { overall: 'ENVIRONMENT_BLOCKED' }),
    toolMissing: entry('missing', toolMissing, { overall: 'NOT_VERIFIED' }),
    noCommand: entry('none', g => passed(g, { command: '' })),
    noExitCode: entry('none', g => passed(g, { exit_code: undefined })),
    notRun: entry('none', notRun, { overall: 'NOT_VERIFIED' }),
    omitted: entry('none', () => []),
    zeroTests: entry('none', g => passed(g, { tests_run: 0 }), { testsOnly: true }),
    noTestCount: entry('pass', g => passed(g, { tests_run: undefined }), { testsOnly: true }),
    notConfigured: entry('skip', notConfigured),
    nothingConfigured: { states: gates => Object.fromEntries(gates.map(g => [g, 'skip'])), body: gates => ({ overall: 'NOT_VERIFIED', checks: gates.map(notConfigured), failures: [] }) },
    // Several commands for one gate: the worst one counts, in any order.
    passThenFail: entry('fail', g => [passed(g), failedCheck(g)], { overall: 'FAILED' }),
    failThenPass: entry('fail', g => [failedCheck(g), passed(g)], { overall: 'FAILED' }),
    passThenNotRun: entry('none', g => [passed(g), notRun(g)], { overall: 'NOT_VERIFIED' }),
    skipThenPass: entry('pass', g => [notConfigured(g), passed(g)], { testsFree: true }),
    missingThenEnv: entry('env', g => [toolMissing(g), envBlocked(g)], { overall: 'ENVIRONMENT_BLOCKED' }),
    // News about a gate that belongs to the other reporter: bad news counts, good news doesn't.
    foreignFail: entry('pass', good, { overall: 'FAILED', foreign: ['fail', failedCheck] }),
    foreignEnv: entry('pass', good, { overall: 'ENVIRONMENT_BLOCKED', foreign: ['env', g => envBlocked(g)] }),
    foreignTool: entry('pass', good, { overall: 'NOT_VERIFIED', foreign: ['missing', toolMissing] }),
    foreignPass: entry('pass', good, { foreign: ['pass', good] }),
    wrongRoot: entry('none', good, { target: WRONG, worthless: true }),
    wrongRootPath: entry('none', good, { target: { root: '/somewhere/else' }, worthless: true }),
    wrongRootId: entry('none', good, { target: { root_id: '1:7' }, worthless: true }),
    wrongRootFailed: entry('none', failedCheck, { overall: 'FAILED', target: WRONG, worthless: true }),
    staleBefore: entry('none', good, { target: { reviewed_before: hex('ff', 1) }, worthless: true, gitOnly: true }),
    changedDuring: entry('none', good, { target: { reviewed_after: hex('ff', 1) }, worthless: true, gitOnly: true }),
    noFingerprint: entry('none', good, { target: { reviewed_before: '', reviewed_after: '' }, worthless: true, gitOnly: true }),
    noTarget: entry('none', good, { target: null, worthless: true }),
    // The verdict contradicts the checks and doesn't say which one is wrong, so all are worthless.
    contradiction: entry('none', good, { overall: 'FAILED', verdictOnly: true, worthless: true }),
    contradictionEnv: entry('none', good, { overall: 'ENVIRONMENT_BLOCKED', verdictOnly: true, worthless: true }),
    // So it does when another check gives no answer: nothing that failed was named.
    failedNotRun: entry('none', notRun, { overall: 'FAILED', rest: 'none', verdictOnly: true }),
    failedToolMissing: entry('missing', toolMissing, { overall: 'FAILED', rest: 'none', verdictOnly: true }),
    // Two commands fail but only one old failure is listed: the other one is new.
    oldFailureHidesNew: entry('fail', g => [failedCheck(g), failedCheck(g)], { overall: 'FAILED', failures: [true] }),
    envAlsoListed: entry('env', g => envBlocked(g), { overall: 'ENVIRONMENT_BLOCKED', failures: [false] }),
    failureWithoutAge: entry('fail', failedCheck, { overall: 'FAILED', failures: [undefined] }),
  }
})()
const onTarget = (ctx, over) => (over === null ? null : target(ctx.v, over))
const others = (gates, checks) => Object.keys(ALL).filter(g => !gates.includes(g) && !checks.some(c => c.gate === g)).map(covered)
function statesIn(r, gates, ctx) {
  const states = r.states(gates)
  // "Not configured" is no answer for tests when the probe found some.
  if (ctx.configured.tests && states.tests && (states.tests === 'skip' || (r.testsFree && gates[0] === 'tests'))) states.tests = 'none'
  return states
}

function alphonseOutcomes() {
  const out = {}
  for (const [name, r] of Object.entries(REPORTS)) {
    out[name] = {
      testsFirst: r.testsOnly, gitOnly: r.gitOnly, writes: r.writes, needsForeign: name.startsWith('foreign'),
      facts: ctx => ({ gates: statesIn(r, ctx.gates, ctx) }),
      reply: ctx => { const body = r.body(ctx.gates); return alphonseReply(ctx.v, { ...body, checks: body.checks.concat(others(ctx.gates, body.checks)), target: onTarget(ctx, r.where) }) },
    }
  }
  const nothing = ctx => ({ gates: Object.fromEntries(ctx.gates.map(g => [g, 'none'])) })
  out.lost = { lost: true, facts: nothing, reply: () => null }
  out.threw = { lost: true, facts: nothing, reply: () => { throw new Error('schema') } }
  return out
}
function lawlietChecks() {
  const out = {}
  const gates = ['lint', 'types']
  for (const [name, r] of Object.entries(REPORTS)) {
    if (r.testsOnly || r.verdictOnly) continue
    const { overall, ...body } = r.body(gates)
    const unhappy = body.failures.length > 0 || body.checks.some(c => ['failed', 'tool_missing', 'env_blocked'].includes(c.status))
    // Only his own gates account for an objection that cites nothing.
    const own = r.states(gates)
    const accounted = r.worthless || gates.some(g => !['pass', 'skip'].includes(own[g]))
    out[name] = {
      gitOnly: r.gitOnly, writes: r.writes, held: unhappy && accounted, unclear: unhappy && Boolean(r.worthless), open: unhappy && !accounted,
      facts: ctx => ({ gates: statesIn(r, gates, ctx) }),
      reply: ctx => lawlietReply(ctx.v, ctx.scopeIds, { ...body, verdict: unhappy ? 'NEEDS_CHANGES' : 'APPROVED', checks: body.checks.concat(others(gates, body.checks)), target: onTarget(ctx, r.where) }),
    }
  }
  return out
}
const clean = () => ({ gates: { lint: 'pass', types: 'pass' } })
const asFinding = ([severity, line, issue]) => finding(severity, line, undefined, issue)
const review = (findings, over = {}) => ctx => lawlietReply(ctx.v, ctx.scopeIds, { verdict: findings.length ? 'NEEDS_CHANGES' : 'APPROVED', findings: findings.map(asFinding), ...over })
const lens = findings => ctx => panelReply(ctx.scopeIds, { verdict: findings.length ? 'NEEDS_CHANGES' : 'APPROVED', findings: findings.map(asFinding) })
const ballot = (...choices) => ctx => ({ ...ctx.scopeIds, votes: ctx.ids.flatMap(id => choices.map(vote => ({ id, vote, reason: 'because' }))) })
const itemsFor = (ctx, ...statuses) => ctx.ids.flatMap(id => statuses.map(status => ({ id, item: id, status })))
const WRONG_SCOPE = { scope_id: hex('ff', 2) }
const WRONG_END = { end_id: hex('ff', 3) }

const OUTCOMES = {
  'Probe start': {
    ok: { reply: ctx => probeReply(ctx.v, ctx.prompt, ctx.world) },
    userEdited: { relaunchOnly: true, edits: true, reply: ctx => probeReply(ctx.v, ctx.prompt, ctx.world) },
    lost: { ends: 'blocked', reply: () => null },
    badPath: { ends: 'blocked', reply: () => ({ ok: false, error: 'not a directory' }) },
    noGit: { noGit: true, reply: ctx => ({ ...noGitReply(), ...ctx.world }) },
  },
  Probe: {
    ok: { reply: ctx => (ctx.noGit ? { ...noGitReply(), ...ctx.world } : probeReply(ctx.v, ctx.prompt, ctx.world)) },
    lost: { ends: 'blocked', reply: () => null },
    replaced: { ends: 'blocked', reply: ctx => probeReply(ctx.v, ctx.prompt, { root_id: '1:43' }) },
    otherBase: { ends: 'blocked', gitOnly: true, reply: ctx => probeReply(ctx.v, ctx.prompt, { base: hex('ac', 9) }) },
    noFixDiff: { ends: 'blocked', gitOnly: true, reply: ctx => probeReply(ctx.v, ctx.prompt, { fix_scope_id: '' }) },
  },
  // The directory after the checks. changed: someone edited a reviewed file meanwhile.
  Recheck: {
    ok: { reply: ctx => recheckReply(ctx.v, ctx.prompt) },
    changed: { edits: true, reply: ctx => recheckReply(ctx.v, ctx.prompt) },
    miscopied: { miscopied: true, reply: ctx => recheckReply(ctx.v, ctx.prompt, { reviewed_id: hex('ff', 4) }) },
    lost: { unusable: true, reply: () => null },
    replaced: { unusable: true, reply: ctx => recheckReply(ctx.v, ctx.prompt, { root_id: '1:43' }) },
    noId: { unusable: true, reply: ctx => recheckReply(ctx.v, ctx.prompt, { reviewed_id: '' }) },
  },
  Loid: {
    ok: { edits: true, reply: ctx => loidReply({ items: itemsFor(ctx, 'done') }) },
    idle: { reply: ctx => loidReply({ items: itemsFor(ctx, 'done') }) },
    skipped: { edits: true, skips: true, needsFindings: true, reply: ctx => loidReply({ items: itemsFor(ctx, 'skipped') }) },
    unlisted: { edits: true, skips: true, needsFindings: true, reply: () => loidReply() },
    doneAndSkipped: { edits: true, skips: true, needsFindings: true, reply: ctx => loidReply({ items: itemsFor(ctx, 'done', 'skipped') }) },
    partial: { edits: true, leaves: 'partial', reply: ctx => loidReply({ status: 'partial', items: itemsFor(ctx, 'done') }) },
    planItemSkipped: { edits: true, leaves: 'item', reply: ctx => loidReply({ items: [...itemsFor(ctx, 'done'), { item: 'docs', status: 'skipped' }] }) },
    escalation: { ends: 'escalation', reply: () => loidReply({ status: 'escalation', escalation: '<escalation>x</escalation>' }) },
    escalationAfterEdits: { edits: true, ends: 'escalation', reply: () => loidReply({ status: 'escalation' }) },
    doneWithEscalation: { edits: true, ends: 'escalation', reply: ctx => loidReply({ items: itemsFor(ctx, 'done'), escalation: '<escalation type="x">y</escalation>' }) },
    blocked: { ends: 'blocked', reply: () => loidReply({ status: 'blocked', blocker: 'npm broke' }) },
    wrongRoot: { ends: 'blocked', reply: () => loidReply({ root: '/somewhere/else' }) },
    lost: { silent: true, ends: 'blocked', reply: () => null },
    threw: { silent: true, ends: 'blocked', reply: () => { throw new Error('stalled') } },
  },
  Lawliet: {
    ...lawlietChecks(),
    error: { facts: clean, raises: [['ERROR', 1]], reply: review([['ERROR', 1]]) },
    warning: { facts: clean, raises: [['WARNING', 1]], reply: review([['WARNING', 1]]) },
    twoErrors: { facts: clean, raises: [['ERROR', 1], ['ERROR', 2]], reply: review([['ERROR', 1], ['ERROR', 2]]) },
    approvedWithError: { facts: clean, raises: [['ERROR', 1]], reply: review([['ERROR', 1]], { verdict: 'APPROVED' }) },
    info: { facts: clean, reply: review([['INFO', 1]], { verdict: 'APPROVED' }) },
    mismatch: { facts: clean, open: true, reply: review([], { verdict: 'NEEDS_CHANGES', intent_mismatch: 'misses the goal' }) },
    mismatchApproved: { facts: clean, open: true, reply: review([], { intent_mismatch: 'misses the goal' }) },
    uncited: { facts: clean, open: true, reply: review([], { verdict: 'NEEDS_CHANGES' }) },
    // Explained by a check that didn't run: judged there, not an objection for Loid.
    notRunNeedsChanges: { held: true, facts: () => ({ gates: { lint: 'none', types: 'pass' } }), reply: review([], { verdict: 'NEEDS_CHANGES', checks: [notRun('lint'), passed('types')] }) },
    // Tests are not his gate, so a missing answer there explains nothing.
    testsNotRunNeedsChanges: { facts: clean, open: true, reply: review([], { verdict: 'NEEDS_CHANGES', checks: [passed('lint'), passed('types'), notRun('tests')] }) },
    // The same words twice: the worse severity counts.
    infoAndError: { facts: clean, raises: [['ERROR', 1, 'same']], reply: review([['INFO', 1, 'same'], ['ERROR', 1, 'same'], ['WARNING', 1, 'same']]) },
    sameWarning: { facts: clean, raises: [['WARNING', 1, 'same']], reply: review([['WARNING', 1, 'same']]) },
    likeCodex: { facts: clean, raises: [['ERROR', 7, 'null deref']], reply: review([['ERROR', 7, 'null deref']]) },
    otherDiffInfo: { facts: clean, lost: true, gitOnly: true, reply: review([['INFO', 1, 'same']], { ...WRONG_SCOPE, verdict: 'APPROVED' }) },
    otherDiff: { facts: clean, lost: true, gitOnly: true, reply: review([], WRONG_SCOPE) },
    readInPart: { facts: clean, lost: true, gitOnly: true, reply: review([], WRONG_END) },
    otherDiffError: { facts: clean, lost: true, gitOnly: true, raises: [['ERROR', 2]], reply: review([['ERROR', 2]], WRONG_SCOPE) },
    otherDiffLint: { facts: () => ({ gates: { lint: 'fail', types: 'pass' } }), lost: true, gitOnly: true, reply: review([], { ...WRONG_SCOPE, checks: [failedCheck('lint'), passed('types')] }) },
    otherDiffNotRun: { facts: () => ({ gates: { lint: 'none', types: 'pass' } }), lost: true, held: true, gitOnly: true, reply: review([], { ...WRONG_SCOPE, verdict: 'NEEDS_CHANGES', checks: [notRun('lint'), passed('types')] }) },
    otherDiffUncited: { facts: clean, lost: true, open: true, gitOnly: true, reply: review([], { ...WRONG_SCOPE, verdict: 'NEEDS_CHANGES' }) },
    otherDiffMismatch: { facts: clean, lost: true, open: true, gitOnly: true, reply: review([], { ...WRONG_SCOPE, intent_mismatch: 'misses the goal' }) },
    lost: { lost: true, ends: 'blocked', reply: () => null },
    threw: { lost: true, ends: 'blocked', reply: () => { throw new Error('schema') } },
  },
  Alphonse: alphonseOutcomes(),
  Retry: alphonseOutcomes(),
  Codex: {
    ok: { reply: () => codexReply() },
    error: { raises: [['ERROR', 7, 'null deref']], reply: () => codexReply({ verdict: 'BLOCKED', raw: 'BLOCKED\nERROR: src/a.ts:7: null deref' }) },
    warning: { raises: [['WARNING', 7]], reply: () => codexReply({ verdict: 'NEEDS_CHANGES', raw: 'NEEDS_CHANGES\n- **WARNING**: `src/a.ts:7-9`: race' }) },
    approvedWithError: { raises: [['ERROR', 7, 'null deref']], reply: () => codexReply({ raw: 'APPROVED\nERROR: src/a.ts:7: null deref' }) },
    info: { reply: () => codexReply({ raw: 'APPROVED\nINFO: src/a.ts:7: nit' }) },
    uncited: { lost: true, reply: () => codexReply({ verdict: 'BLOCKED', raw: 'BLOCKED\nthis is broken' }) },
    otherLine: { raises: [['ERROR', 8]], reply: () => codexReply({ verdict: 'BLOCKED', raw: 'BLOCKED\nERROR: src/a.ts:8: leak' }) },
    blockedInfoOnly: { lost: true, reply: () => codexReply({ verdict: 'BLOCKED', raw: 'BLOCKED\nINFO: src/a.ts:7: nit' }) },
    halfCited: { lost: true, raises: [['ERROR', 7, 'null deref']], reply: () => codexReply({ verdict: 'BLOCKED', raw: 'BLOCKED\nERROR: src/a.ts:7: null deref\nERROR: the lock is wrong' }) },
    timeout: { lost: true, reply: () => codexReply({ verdict: 'ADVISORY', raw: '', skip_reason: 'timeout' }) },
    timeoutApproved: { lost: true, reply: () => codexReply({ skip_reason: 'timeout' }) },
    unparseable: { lost: true, reply: () => codexReply({ verdict: 'UNPARSEABLE', raw: 'NOT APPROVED' }) },
    notRun: { lost: true, reply: () => codexReply({ codex_ran: false, verdict: '', raw: '' }) },
    lost: { lost: true, reply: () => null },
    threw: { lost: true, reply: () => { throw new Error('x') } },
  },
  Lens: {
    ok: { reply: lens([]) },
    error: { raises: [['ERROR', 1]], reply: lens([['ERROR', 1]]) },
    warning: { raises: [['WARNING', 3]], reply: lens([['WARNING', 3]]) },
    uncited: { lost: true, reply: ctx => panelReply(ctx.scopeIds, { verdict: 'NEEDS_CHANGES' }) },
    otherDiff: { lost: true, gitOnly: true, reply: ctx => panelReply({ ...ctx.scopeIds, ...WRONG_SCOPE }) },
    readInPart: { lost: true, gitOnly: true, reply: ctx => panelReply({ ...ctx.scopeIds, ...WRONG_END }) },
    lost: { lost: true, reply: () => null },
  },
  Vote: {
    accept: { reply: ballot('ACCEPT') },
    reject: { rejects: true, reply: ballot('REJECT') },
    modify: { reply: ballot('MODIFY') },
    contradicts: { reply: ballot('REJECT', 'ACCEPT') },
    silent: { lost: true, reply: ballot() },
    otherDiff: { lost: true, gitOnly: true, reply: ctx => ({ ...ballot('REJECT')(ctx), ...WRONG_SCOPE }) },
    lost: { lost: true, reply: () => null },
  },
}
// Fresh reviewers answer in the shape of a lens; Lawliet only adds intent_mismatch. An uncited objection is his
// objection to Loid, but a lens that objects without a finding is lost.
const freshWith = (findings, over = {}, ids = {}) => ctx => panelReply({ ...ctx.scopeIds, ...ids }, { verdict: findings.length ? 'NEEDS_CHANGES' : 'APPROVED', findings: findings.map(asFinding), ...over })
OUTCOMES.Fresh = {
  ok: { reply: freshWith([]) },
  okWrites: { writes: true, reply: freshWith([]) },  // a file outside the review changes meanwhile
  error: { raises: [['ERROR', 1]], reply: freshWith([['ERROR', 1]]) },
  warning: { raises: [['WARNING', 3]], reply: freshWith([['WARNING', 3]]) },
  twoErrors: { raises: [['ERROR', 1], ['ERROR', 2]], reply: freshWith([['ERROR', 1], ['ERROR', 2]]) },
  info: { reply: freshWith([['INFO', 1]], { verdict: 'APPROVED' }) },
  uncited: { facts: ctx => (ctx.name === 'lawliet' ? { open: true } : { lost: true }), reply: freshWith([], { verdict: 'NEEDS_CHANGES' }) },
  mismatch: { only: 'lawliet', open: true, reply: freshWith([], { intent_mismatch: 'misses the goal' }) },
  otherDiff: { lost: true, gitOnly: true, reply: freshWith([], {}, WRONG_SCOPE) },
  otherDiffError: { lost: true, gitOnly: true, raises: [['ERROR', 2]], reply: freshWith([['ERROR', 2]], {}, WRONG_SCOPE) },
  readInPart: { lost: true, gitOnly: true, reply: freshWith([], {}, WRONG_END) },
  lost: { lost: true, reply: () => null },
  threw: { lost: true, reply: () => { throw new Error('schema') } },
}
OUTCOMES.FreshAgain = OUTCOMES.Fresh  // the second attempt
OUTCOMES.FreshVote = OUTCOMES.Vote
OUTCOMES.FreshProbe = OUTCOMES.Recheck
OUTCOMES.FreshProbe2 = OUTCOMES.Recheck
OUTCOMES.Again = OUTCOMES.Lawliet  // his second attempt
OUTCOMES.Recheck2 = OUTCOMES.Recheck
// What a second attempt repairs when everyone else is fine. The code is sound in all of these.
const EVIDENCE_SLIPS = ['wrongRoot', 'wrongRootPath', 'wrongRootId', 'staleBefore', 'changedDuring', 'noFingerprint', 'noTarget', 'noCommand', 'noExitCode', 'notRun', 'omitted']
const SLIPS = {
  Lawliet: [...EVIDENCE_SLIPS, 'wrongRootFailed', 'otherDiff', 'readInPart', 'otherDiffInfo', 'otherDiffNotRun'],
  Alphonse: [...EVIDENCE_SLIPS, 'wrongRootFailed', 'zeroTests', 'envNoSignature', 'envNoCommand', 'contradiction', 'contradictionEnv', 'failedNotRun', 'notConfigured', 'lost', 'threw'],
  Recheck: ['miscopied', 'lost', 'replaced', 'noId'],
  Codex: ['timeout', 'uncited', 'unparseable', 'lost', 'threw'],
  Lens: ['uncited', 'otherDiff', 'readInPart', 'lost'],
  Fresh: ['otherDiff', 'readInPart', 'lost', 'threw'],
}
for (const [kind, slips] of Object.entries(SLIPS)) for (const n of slips) OUTCOMES[kind][n].slip = true

// ---------- exploring ----------
const CUT = Symbol('cut')
// Ids of the findings listed in a prompt, as in `- B3 ERROR src/a.ts:1 ...`.
const idsIn = (prompt, letter) => prompt.split(`\n- ${letter}`).slice(1).map(l => l.match(/^(\d+) (ERROR|WARNING) /)).filter(Boolean).map(m => letter + m[1])

const KINDS = { 'Probe after again': 'Recheck2', 'Probe after': 'Recheck', 'Alphonse retry': 'Retry', 'Lawliet again': 'Again' }
const FRESH_KINDS = { 'Fresh vote': 'FreshVote', 'Fresh again': 'FreshAgain', Fresh: 'Fresh', 'Probe fresh again': 'FreshProbe2', 'Probe fresh': 'FreshProbe' }
// 'Lens security r2' -> { kind: 'Lens', name: 'security', round: 2 }; 'Fresh security r2 p1' adds fresh: 1
function parseLabel(label, startRound) {
  const fresh = label.match(/^(Fresh vote|Fresh again|Fresh|Probe fresh again|Probe fresh)(?: (\w+))? r(\d+) p(\d+)$/)
  if (fresh) return { kind: FRESH_KINDS[fresh[1]], name: fresh[2] || '', round: Number(fresh[3]), fresh: Number(fresh[4]) }
  if (label === 'Probe start') return { kind: label, name: '', round: startRound }
  if (label === 'Loid: implement') return { kind: 'Loid', name: '', round: startRound }
  const m = label.match(/^(Loid|Probe after again|Probe after|Alphonse retry|Lawliet again|[A-Z][a-z]+)(?:: fix round| (\w+))? r?(\d+)$/)
  if (!m) throw new Error(`unknown label ${label}`)
  return { kind: KINDS[m[1]] || m[1], name: m[2] || '', round: Number(m[3]) }
}

// What the orchestrator passes back, as skills/verification-gates/references/workflow-relaunch.md says.
function relaunchArgs(args, result, { withTree = true } = {}) {
  return {
    ...args, start_round: result.rounds_used, review_base: result.review_base, withheld_id: result.withheld_id, prior_tree: withTree ? result.tree : undefined, prior_findings: result.open_findings, prior_incomplete: result.loid_incomplete,
    prior_degraded: result.review_degraded, prior_rejected: result.panel ? result.panel.rejected : [], extra_round: result.status === 'capped',
  }
}

// Run one launch, and the model's relaunches after it; choose(names) picks the outcome of each dispatch.
async function runOnce(script, model, choose, onRound) {
  const launches = []
  let version = 0
  let written = 0
  let probed = '0'  // the state the last probe saw, which is the one under review
  let noGit = false
  let cut
  const cutOff = new Promise(resolve => { cut = resolve })
  const agent = async (prompt, options) => {
    const { args, events } = launches[launches.length - 1]
    const { kind, name, round, fresh = 0 } = parseLabel(options.label, Number(args.start_round) || 0)
    const pass = events.filter(e => e.kind === 'Loid').length + (kind === 'Loid' ? 1 : 0)
    if (pass > 8) { cut(new Error('no end after 8 rounds')); return new Promise(() => {}) }
    if (kind === 'Loid' && onRound && launches.length + pass > 2 && !onRound({ round, prompt, launches, state: stateOf(version, written) })) { cut(CUT); return new Promise(() => {}) }
    const full = noGit || !prompt.includes(`fix-${probed}.diff`)
    const ctx = {
      noGit, prompt, name, configured: model.configured || ALL, world: model.configured ? { configured: model.configured } : {},
      scopeIds: noGit ? { scope_id: '', end_id: '' } : idsOf(probed, !full),
      ids: kind === 'Vote' || kind === 'FreshVote' ? idsIn(prompt, 'F') : kind === 'Loid' ? idsIn(prompt, 'B') : [],
      gates: kind === 'Retry' ? Object.keys(ALL).filter(g => prompt.split('\n')[0].includes(`${g} (`)) : ['tests', 'build'],
    }
    const table = OUTCOMES[kind]
    const slipped = model.slips && launches.some(l => l.events.filter(e => e.fact.slip).length >= model.slips)
    const names = ((!slipped && model.outcomes[kind]) || [kind === 'Vote' || kind === 'FreshVote' ? 'accept' : 'ok']).filter(n => {
      const o = table[n]
      return !(o.needsFindings && !ctx.ids.length) && !(o.only && o.only !== name) && !(o.gitOnly && noGit) && !(o.relaunchOnly && launches.length < 2)
        && !(o.testsFirst && ctx.gates[0] !== 'tests') && !(o.needsForeign && ctx.gates.length === 4)
    })
    const outcome = choose(names)
    const raw = table[outcome]
    const fact = { gates: {}, raises: [], ...raw, ...(raw.facts ? raw.facts(ctx) : {}) }
    if (fact.noGit) noGit = true
    if (fact.edits) version++
    if (fact.writes) written++
    const state = stateOf(version, written)
    if (kind.startsWith('Probe')) probed = state
    ctx.v = kind.startsWith('Probe') || kind.startsWith('Recheck') || kind.startsWith('FreshProbe') ? state : probed
    events.push({ kind, name, round, fresh, pass, outcome, fact, full, state, noGit, asked: kind === 'Retry' ? ctx.gates : [], prompt, options })
    return fact.reply(ctx)
  }
  let args = model.args
  for (let i = 0; i <= (model.relaunches || 0); i++) {
    launches.push({ args, events: [], result: null })
    const result = await Promise.race([script(agent, parallel, () => {}, () => {}, args), cutOff])
    if (result === CUT) return { cut: true, launches }
    if (result instanceof Error) throw result
    launches[i].result = result
    if (!['escalation', 'capped', 'unverified'].includes(result.status) || !result.review_base) break
    args = relaunchArgs(args, result, model)
  }
  return { launches }
}

// Depth-first over all choice sequences, by replaying prefixes.
async function explore(script, model, visit, limit = Infinity) {
  let prefix = []
  const seen = new Map()
  for (let paths = 1; ; paths++) {
    const taken = []
    const choose = names => {
      const i = taken.length < prefix.length ? prefix[taken.length] : 0
      taken.push([i, names.length])
      return names[i]
    }
    // Two rounds with the same Loid prompt and the same relevant past have the same future.
    const onRound = model.compose ? ({ round, prompt, launches, state }) => {
      const here = taken.map(t => t[0]).join(',')
      const { events } = launches[launches.length - 1]
      const ids = new Map()  // ids count up over a run; only their order matters later
      const findings = prompt.replace(/\bB\d+\b/g, b => { if (!ids.has(b)) ids.set(b, `b${ids.size}`); return ids.get(b) })
      const key = [launches.length, round, events.filter(e => e.kind === 'Loid').length, pastOf(launches, state), findings].join('\n')
      if (!seen.has(key)) seen.set(key, here)
      return seen.get(key) === here
    } : null
    let outcome
    try { outcome = await runOnce(script, model, choose, onRound) } catch (e) { outcome = { error: e, launches: [] } }
    const stop = !outcome.cut && visit(outcome) === false
    while (taken.length && taken[taken.length - 1][0] + 1 >= taken[taken.length - 1][1]) taken.pop()
    if (stop || !taken.length || paths >= limit) return { paths, states: seen.size }
    prefix = taken.map(t => t[0])
    prefix[prefix.length - 1]++
  }
}
const isReview = e => ['Lawliet', 'Again', 'Lens', 'Codex'].includes(e.kind)
const reviewerOf = e => e.name || ({ Retry: 'alphonse', Again: 'lawliet' }[e.kind] || e.kind.toLowerCase())
const counts = e => !e.fact.lost && !e.fact.held  // a review that someone can rely on
const statesOf = (events, kind) => events.filter(e => e.kind === kind && !e.fact.ends).map(e => e.state)
// The answer about the directory after the checks that counts: { state, lost, stale }. A second one
// is needed when the first says nothing or that reviewed files changed.
function settled(round) { return settledAfter(round.filter(e => e.kind.startsWith('Recheck')), statesOf(round, 'Probe')[0]) }
// The same for the probe after a fresh pass: its answers and the state that was reviewed.
const freshSettled = (round, pass) => settledAfter(round.filter(e => e.fresh === pass && e.kind.startsWith('FreshProbe')), statesOf(round, 'Probe')[0])
function settledAfter(answers, reviewed) {
  const read = e => ({ state: e.state, lost: Boolean(e.fact.unusable), stale: Boolean(e.fact.miscopied) || versionOf(e.state) !== versionOf(reviewed) })
  return { ...(answers.length ? read(answers[answers.length - 1]) : {}), asked: answers.length, again: answers.length > 0 && (read(answers[0]).lost || read(answers[0]).stale) }
}
// The state in which the findings were last judged: after the checks of a round or after one of its fresh passes.
const judgedIn = events => {
  const answers = [...new Set(events.map(e => e.pass))].flatMap(p => {
    const round = events.filter(e => e.pass === p)
    return [settled(round), ...[...new Set(round.filter(e => e.fresh).map(e => e.fresh))].map(f => freshSettled(round, f))]
  })
  const last = answers.filter(x => x.asked && !x.lost).pop()
  return last && last.state
}
// Whose valid reviews of earlier passes cover everything up to this state.
const coveredAt = (events, state) => new Set(events.filter(e => isReview(e) && counts(e) && state !== undefined && events.some(p => p.kind === 'Probe' && p.pass === e.pass && p.state === state)).map(reviewerOf))
// What the past can still influence besides the open findings: who has read everything, and
// whether the directory changed since the last review or since the findings were judged.
function pastOf(launches, state) {
  const { events } = launches[launches.length - 1]
  const seen = statesOf(events, 'Probe').pop()
  const judged = launches.map(l => judgedIn(l.events) || (l === launches[0] ? statesOf(l.events, 'Probe start')[0] : undefined)).filter(Boolean).pop()
  return [[...coveredAt(events, seen)].sort().join(), seen === state, judged === state].join(' ')
}

// ---------- what the documents require ----------
const FIX_ROUNDS = { fast: 1, standard: 2, thorough: 3 }
// The clean fresh passes in a row that a profile needs. Written down here, apart from the script.
const FRESH_REQUIRED = { fast: 0, standard: 1, thorough: 2 }
const OWNER = { tests: 'Alphonse', build: 'Alphonse', types: 'Lawliet', lint: 'Lawliet' }

// Findings of the model: { id, line, authors, severity }. The same id is the same finding, and
// two reports of it add up: everyone who raised it, at the worse severity.
function addTo(findings, f) {
  const known = findings.get(f.id)
  findings.set(f.id, !known ? f : { ...known, severity: [known.severity, f.severity].includes('ERROR') ? 'ERROR' : 'WARNING', authors: [...new Set([...known.authors, ...f.authors])] })
}
const nameOf = f => `${f.line} ${[...f.authors].sort().join('+')}`
const fromCodex = f => f.authors.join() === 'codex'

// The findings one round leaves standing after the panel's vote.
const NORMAL_KINDS = { review: isReview, vote: 'Vote' }
const FRESH_REVIEW = e => e.kind === 'Fresh' || e.kind === 'FreshAgain'
function standing(round, panel, kinds = NORMAL_KINDS) {
  const raised = new Map()
  // The panel judges everything about one line as one finding; without it the words decide.
  for (const e of round.filter(kinds.review)) for (const [severity, line, words = `${severity} at ${line}`] of e.fact.raises) addTo(raised, { id: panel.length ? line : `${line} ${words}`, line, severity, authors: [reviewerOf(e)] })
  return [...raised.values()].filter(f => {
    const voters = panel.length ? ['lawliet', ...panel].filter(v => !f.authors.includes(v)) : []
    const rejects = round.filter(e => e.kind === kinds.vote && voters.includes(e.name) && e.fact.rejects).length
    const size = voters.length + f.authors.length - 1  // each further author is a vote to keep it
    return !(f.severity === 'ERROR' ? rejects > size / 2 : rejects > 0 && rejects >= size / 2)
  }).map(f => (panel.length ? { ...f, id: nameOf(f) } : f))
}

// What the checks of one round are worth. The owner answers for a gate, the retry for the
// gates it was asked about; anyone else can only add bad news.
function gateStates(round) {
  const retry = round.find(e => e.kind === 'Retry')
  // After a second attempt, only bad news is left of Lawliet's first checks.
  const again = round.some(e => e.kind === 'Again' && !e.fact.ends)
  const owns = (e, gate) => (e.kind === 'Lawliet' ? !again : true) && (e.kind === 'Again' ? 'Lawliet' : e.kind) === OWNER[gate]
  const out = {}
  for (const gate of Object.keys(ALL)) {
    const asked = retry && retry.asked.includes(gate)
    const states = round.filter(e => e.fact.gates[gate] && (asked ? e === retry : owns(e, gate) || isBad(e.fact.gates[gate])))
      .map(e => e.fact.gates[gate])
    out[gate] = SEVERITY.find(x => states.includes(x)) || 'none'
  }
  return out
}
const gatesIn = (gates, state) => Object.keys(ALL).filter(g => gates[g] === state)
function gapOf(gates, reviewGap) {
  for (const [state, gap] of [['old', 'preexisting_failures'], ['none', 'no_evidence'], ['missing', 'tool_missing'], ['env', 'environment_blocked']]) if (gatesIn(gates, state).length) return gap
  return !gatesIn(gates, 'pass').length ? 'nothing_configured' : reviewGap
}

// The fresh passes after a round with nothing open and complete evidence, until enough in a row are clean.
// Returns { status, gap } when the launch ends, or { open }: what the passes found.
function freshRun(round, panel, git, need, at) {
  const who = ['lawliet', ...panel]
  at.clean = 0
  for (let p = 1; at.clean < need; p++) {
    const ev = round.filter(e => e.fresh === p)
    const attempts = w => ev.filter(e => FRESH_REVIEW(e) && e.name === w)
    if (who.some(w => !attempts(w).length)) return { status: 'a fresh pass by every reviewer' }
    const lost = who.filter(w => attempts(w).pop().fact.lost)
    const kept = new Map()
    standing(ev, panel, { review: FRESH_REVIEW, vote: 'FreshVote' }).forEach(f => addTo(kept, f))
    if (ev.some(e => e.fact.open)) addTo(kept, { id: 'intent', line: 'intent', severity: 'ERROR', authors: ['lawliet'] })
    const after = git ? freshSettled(round, p) : { asked: 0 }
    if (git && !after.asked) return { status: 'a probe after the fresh pass' }
    const open = [...kept.values()]
    at.open = open
    const doubt = git && (after.lost || after.stale)
    at.fresh.passes++
    at.fresh.added += open.length
    const clean = !open.length && !lost.length && !doubt
    at.fresh.clean = clean ? at.clean + 1 : 0
    at.freshLog.push({ round: at.round, pass: p, kept: open, lost, clean })
    at.judged = !git || after.lost ? undefined : after.state
    if (doubt) for (const g of Object.keys(ALL)) if (!isBad(at.gates[g])) at.gates[g] = 'none'
    if (git && after.lost) return { status: 'blocked' }
    if (open.length) return { open }
    if (doubt) return { status: 'unverified', gap: 'no_evidence' }
    if (lost.length) return { status: 'unverified', gap: 'no_fresh_review' }
    at.clean++
  }
  return { open: [] }
}

// Replays one launch on the facts alone. open: what was open before it; judged: the state in
// which that was judged, if the launch was told; returns what the launch must report.
function expectation({ args, events }, open, judged) {
  const panel = args.panel || []
  const first = (Number(args.start_round) || 0) + (args.extra_round ? 1 : 0)
  const exact = args.fix_rounds != null  // a limit the caller set has no automatic extra round
  const limit = args.extra_round ? first : exact ? args.fix_rounds : FIX_ROUNDS[args.profile]
  const at = { status: '', open, gates: null, gap: '', round: first, retries: [], reviewGap: 'no_review', judged, fresh: { needed: FRESH_REQUIRED[args.profile], passes: 0, added: 0, clean: 0 }, freshLog: [] }
  const begin = events[0]
  if (begin.fact.ends) return { ...at, status: 'blocked', round: Number(args.start_round) || 0 }
  const git = !begin.noGit
  // Nothing can show that a finding was fixed without the tree it was judged on.
  if (git && open.length && !args.prior_tree) return { ...at, status: 'blocked', round: Number(args.start_round) || 0 }
  // The change is measured from the start of the first launch, or from the merge base.
  const base = args.review_base ? '0' : args.start_round || args.extra_round || args.prior_findings ? undefined : begin.state
  if (judged === undefined) at.judged = begin.state
  let previous = null
  let extra = exact
  const passes = events.filter(e => e.kind === 'Loid').length
  for (let i = 0; ; i++) {
    at.round = first + i
    if (i >= passes) return { ...at, status: `another round (${at.round})` }
    const whole = events.filter(e => e.pass === i + 1)
    const round = whole.filter(e => !e.fresh)   // the round itself; its fresh passes come after the decision
    const loid = round[0]
    if (i) at.gates = null
    if (loid.fact.ends) return { ...at, status: loid.fact.ends }
    if (round[1].fact.ends || (git && base !== undefined && loid.state === base)) return { ...at, status: 'blocked' }

    // Open after the round: what Loid left, what he can't have fixed, and what the reviews raise.
    // Only a change since they were judged can fix them, and a file that a check wrote is none.
    const unchanged = git && loid.state === at.judged
    const given = at.open.length > 0
    const now = new Map((unchanged || loid.fact.skips ? at.open : []).map(f => [f.id, f]))
    standing(round, panel).forEach(f => addTo(now, f))
    const block = (id, author) => addTo(now, { id, line: id, severity: 'ERROR', authors: [author] })
    if (round.some(e => e.fact.open)) block('intent', 'lawliet')
    const addFailed = () => gatesIn(at.gates, 'fail').forEach(g => block(`check ${g}`, 'checks'))
    at.gates = gateStates(round.filter(e => e.kind !== 'Retry'))
    addFailed()
    const attempts = round.filter(e => ['Lawliet', 'Again'].includes(e.kind))
    // His last answer is the one that counts as his review and can leave an objection standing.
    const answer = attempts.filter(e => !e.fact.ends).pop()
    at.reviewGap = !answer || answer.fact.lost ? 'no_review' : answer.fact.held ? 'objection' : ''
    const gone = attempts.length > 0 && Boolean(attempts[0].fact.ends)

    const asked = now.size || gone ? [] : gatesIn(at.gates, 'none')
    at.retries.push(asked.join())
    if (asked.length) { at.gates = gateStates(round); addFailed() }
    at.open = [...now.values()]
    const after = settled(round)
    if (git && !after.asked) return { ...at, status: 'a probe after the checks' }
    // Good results about reviewed files that changed since, or may have, say nothing about the files there.
    if (git && (after.lost || after.stale)) for (const g of Object.keys(ALL)) if (!isBad(at.gates[g])) at.gates[g] = 'none'
    at.judged = !git || after.lost ? undefined : after.state
    if (gone || (git && after.lost)) return { ...at, status: 'blocked' }
    at.gap = gapOf(at.gates, at.reviewGap)
    let fromFresh = false
    if (!now.size) {
      if (at.gap) return { ...at, status: 'unverified' }
      const out = freshRun(whole, panel, git, FRESH_REQUIRED[args.profile], at)
      if (out.status) return { ...at, ...out }
      if (!out.open.length) return { ...at, status: 'complete' }
      at.open = out.open
      fromFresh = true
    }

    const cites = list => [...new Set(list.map(f => f.line))].sort().join()
    const onlyCodex = list => list.every(fromCodex)
    const errors = list => list.filter(f => f.severity === 'ERROR').length
    if (unchanged && given) return { ...at, status: 'capped' }  // asking Loid again won't help
    if (!panel.length && previous && onlyCodex(at.open) && onlyCodex(previous) && cites(at.open) === cites(previous)) return { ...at, status: 'capped' }
    if (at.round >= limit) {
      // What a fresh pass found was not there when the list last shrank, so it never earns the extra round.
      const progress = !fromFresh && previous && errors(at.open) > 0 && errors(at.open) < errors(previous)
      if (!progress || extra || args.extra_round) return { ...at, status: 'capped' }
      extra = true
    }
    previous = at.open
  }
}

// ---------- comparing ----------
// A finding of the script in the notation of expectation(). One name can stand for two findings
// when the panel changed the words, so the worse severity is compared.
const readFinding = f => {
  const line = f.file === 'intent' ? 'intent' : f.file === 'verification' ? `check ${f.gate}` : f.line
  return { id: ['intent', 'verification'].includes(f.file) ? line : `${line} ${f.issue}`, line, severity: f.severity, authors: f.source.split('+') }
}
const named = findings => [...findings.reduce((all, f) => all.set(nameOf(f), all.get(nameOf(f)) === 'ERROR' ? 'ERROR' : f.severity), new Map())].map(([name, severity]) => `${severity} ${name}`)
const sameSet = (a, b) => { const x = [...new Set(a)].sort().join(' | '); const y = [...new Set(b)].sort().join(' | '); return x === y ? '' : `[${x}] instead of [${y}]` }
const readPrior = prior => (Array.isArray(prior) ? prior.map(readFinding) : prior ? [{ id: 'prior', line: 0, severity: 'ERROR', authors: ['prior'] }] : [])

// Returns the list of differences and broken rules of one path.
function violations({ launches, error }, model) {
  if (error) return [`the script failed: ${error.message}`]
  const out = []
  let open = readPrior(model.args.prior_findings)
  let judged
  launches.forEach((launch, i) => {
    const need = (ok, why) => { if (!ok) out.push(launches.length > 1 ? `launch ${i + 1}: ${why}` : why) }
    const { args, events, result } = launch
    for (const k of ['reason', 'caveats', 'open_findings', 'codex_only', 'review_degraded', 'loid_incomplete', 'rounds_used', 'review_base', 'withheld_id', 'root', 'tree', 'files_path', 'checks', 'panel', 'agents', 'fresh', 'history']) need(k in result, `the result lacks ${k}`)
    if (!STATUSES.includes(result.status)) return need(false, `undefined status ${result.status}`)
    const want = expectation(launch, open, args.prior_tree ? judged : undefined)
    open = want.open
    judged = want.judged
    need(result.status === want.status, `ended ${result.status} instead of ${want.status}`)
    need(result.rounds_used === want.round, `rounds_used is ${result.rounds_used} instead of ${want.round}`)
    const difference = sameSet(named(result.open_findings.map(readFinding)), named(want.open))
    need(!difference, `open findings are ${difference}`)
    if (!events[0].noGit && !events[0].fact.ends) need(result.tree === (want.judged === undefined ? '' : treeOf(want.judged)), `tree is ${result.tree}, not the state in which the findings were judged`)
    if (want.gates) {
      const told = Object.fromEntries(result.checks.map(c => [c.gate, c.state === 'preexisting' ? 'old' : c.state]))
      for (const g of Object.keys(ALL)) need(told[g] === want.gates[g], `${g} is reported as ${told[g]} instead of ${want.gates[g]}`)
    }
    if (result.status === 'unverified') need(result.gap === want.gap && result.reason, `the gap is ${result.gap} instead of ${want.gap}`)
    need(result.codex_only === (want.open.length > 0 && want.open.every(fromCodex) && want.gates !== null && gapOf(want.gates, want.reviewGap) === ''), `codex_only is ${result.codex_only}`)
    const retries = new Map(events.filter(e => e.kind === 'Loid').map(e => [e.pass, '']))
    for (const e of events.filter(x => x.kind === 'Retry')) retries.set(e.pass, retries.get(e.pass) ? 'twice' : e.asked.join())
    want.retries.forEach((asked, n) => need(retries.get(n + 1) === asked, `pass ${n + 1} retried [${retries.get(n + 1)}] instead of [${asked}]`))

    // Coverage: nobody is missing in silence, and everyone sees the whole change once.
    const panel = args.panel || []
    const notes = result.review_degraded
    const mentions = (who, round) => notes.some(d => d.includes(who) && (round === undefined || d.startsWith(`round ${round}:`)))
    const requested = ['lawliet', ...panel, 'alphonse', ...(args.codex ? ['codex'] : [])]
    for (const who of requested) need(events.some(e => reviewerOf(e) === who && e.kind !== 'Vote' && !e.fresh && !e.fact.lost) || mentions(who), `${who} neither reviewed nor is in review_degraded`)
    for (const e of events) if ((e.fact.lost || e.fact.held) && e.kind !== 'Retry') need(mentions(reviewerOf(e), e.round), `the lost ${e.kind} of ${reviewerOf(e)} is not reported`)
    if (args.codex_requested && !args.codex) need(mentions('requested, not run'), 'a requested Codex review was dropped silently')
    for (const e of events.filter(isReview)) {
      // Only who has validly read everything up to the last round may read just what changed since.
      const [seen, last] = [e.pass, e.pass - 1].map(pass => (events.find(p => p.kind === 'Probe' && p.pass === pass) || {}).state)
      const wantsFull = e.noGit || seen === last || !coveredAt(events.filter(p => p.pass < e.pass), last).has(reviewerOf(e))
      need(e.full === wantsFull, `${reviewerOf(e)} got ${e.full ? 'the whole change' : 'only the fix diff'} in pass ${e.pass}`)
    }
    for (const who of requested) {
      const sawAll = events.some(e => reviewerOf(e) === who && e.kind !== 'Vote' && !e.fresh && (e.full || who === 'alphonse') && counts(e))
      if (sawAll) need(!notes.some(d => d.includes(`${who} — did not run (escalation)`) || d.includes(`${who} — did not run (blocked)`)), `${who} reviewed the whole change but is still reported as not run`)
    }
    for (const first of events.filter(e => e.kind === 'Lawliet')) {
      const asked = events.filter(e => e.kind === 'Again' && e.pass === first.pass).length
      need(asked === ((first.fact.lost || first.fact.unclear) && !first.fact.ends ? 1 : 0), `Lawliet was asked ${asked} more time(s) in pass ${first.pass}`)
    }

    // Loid's own report, the panel's record, and the prompts.
    const reports = events.filter(e => e.kind === 'Loid' && !e.fact.silent)
    const carried = args.prior_incomplete || []
    const leaves = carried.some(x => x.startsWith('docs')) || reports.some(e => e.fact.leaves === 'item') || (reports.length ? reports[reports.length - 1].fact.leaves === 'partial' : carried.length > 0)
    need(result.loid_incomplete.length > 0 === leaves, leaves ? 'unfinished plan items are not reported' : 'loid_incomplete names finished work')
    const rejected = result.panel ? result.panel.rejected : []
    need(rejected.every(x => !['intent', 'verification'].includes(x.file)), 'a failed check or an objection was voted on')
    need(rejected.every(x => x.votes.length), 'a rejected finding carries no votes')
    const rounds = [...new Set(events.map(e => e.pass))].filter(p => p && !events[0].noGit).map(p => events.filter(e => e.pass === p))
    const wrote = rounds.some(r => { const s = settled(r); return s.asked && !s.lost && !s.stale && s.state !== statesOf(r, 'Probe')[0] })
    for (const r of rounds) { const s = settled(r); need(s.asked === (s.asked ? (s.again ? 2 : 1) : 0), `the probe after the checks ran ${s.asked} time(s)`) }
    // Sound work completes: nobody found anything, and at most one process mistake that can be repaired.
    const odd = events.filter(e => !['ok', 'okWrites', 'accept'].includes(e.outcome))
    if (launches.length === 1 && !args.prior_findings && (args.start_round || 0) === 0 && (!odd.length || (odd.length === 1 && odd[0].fact.slip))) need(result.status === 'complete', `sound work ended ${result.status} after ${odd.length ? `one ${odd[0].kind} ${odd[0].outcome}` : 'no mistake'}`)
    need(!wrote || result.caveats.some(c => c.includes('files outside the review changed while the checks ran')), 'files written by the checks are not mentioned')
    const wroteFresh = rounds.some(r => [...new Set(r.filter(e => e.fresh).map(e => e.fresh))].some(p => { const s = freshSettled(r, p); return s.asked && !s.lost && !s.stale && s.state !== (p > 1 ? freshSettled(r, p - 1) : settled(r)).state }))
    need(wroteFresh === result.caveats.some(c => c.includes('changed during a fresh re-review pass')), `the caveat about files that changed during a fresh pass is ${wroteFresh ? 'missing' : 'wrong'}`)
    const lastPass = events[events.length - 1].pass
    const uncounted = Boolean(want.gates) && want.gates.tests === 'pass' && events.some(e => e.pass === lastPass && e.outcome === 'noTestCount')
    need(result.caveats.some(c => c.includes('test count not reported')) === uncounted, 'the caveat about a missing test count is wrong')
    for (const e of events) {
      need(!/`git diff [0-9a-f<]/.test(e.prompt), `${e.kind} is told to diff against a tree`)
      if (e.kind === 'Lens' || e.kind === 'Vote' || e.kind === 'FreshVote' || (FRESH_REVIEW(e) && e.name !== 'lawliet')) need(e.options.agentType === 'agent-flow:Panelist', `${e.kind} does not run as Panelist`)
      if (FRESH_REVIEW(e) && e.name === 'lawliet') need(e.options.agentType === 'agent-flow:Lawliet', 'a fresh Lawliet does not run as Lawliet')
    }
    telemetry(launch, want, args, need)
    return undefined
  })
  return out
}

// What each round reported about its reviewers and the fresh passes, against what the facts say.
function telemetry({ events, result }, want, args, need) {
  const panel = args.panel || []
  const firstRound = (Number(args.start_round) || 0) + (args.extra_round ? 1 : 0)
  need(result.agents === events.length, `agents is ${result.agents} for ${events.length} dispatch(es)`)
  const count = n => (n > 5 ? 6 : n)
  for (const h of result.history) {
    const round = events.filter(e => e.pass === h.round - firstRound + 1)
    const byPanel = f => f.authors.every(a => panel.includes(a))
    const only = standing(round, panel).filter(byPanel).length + want.freshLog.filter(x => x.round === h.round).flatMap(x => x.kept).filter(byPanel).length
    need(h.panel_only.length === count(only), `round ${h.round} reports ${h.panel_only.length} panel-only entries for ${only} finding(s)`)
  }
  // Fresh passes: the required number, who ran, and what each pass reported.
  const needed = FRESH_REQUIRED[args.profile]
  need(needed ? Boolean(result.fresh) && result.fresh.needed === needed : result.fresh === null, `fresh is ${JSON.stringify(result.fresh)} in ${args.profile}`)
  if (needed && result.fresh) {
    need(result.fresh.passes === want.fresh.passes && result.fresh.added === want.fresh.added, `fresh reports ${result.fresh.passes} pass(es) with ${result.fresh.added} added, not ${want.fresh.passes} with ${want.fresh.added}`)
    need(result.fresh.clean === want.fresh.clean, `fresh.clean is ${result.fresh.clean}, not ${want.fresh.clean}`)
    need(result.status !== 'complete' || result.fresh.clean === needed, `complete after ${result.fresh.clean} clean pass(es), ${needed} needed`)
  }
  const key = e => `${e.round}.${e.fresh}`
  need(sameSet(events.filter(e => e.kind === 'Fresh').map(key), want.freshLog.map(x => `${x.round}.${x.pass}`)) === '', `fresh passes ran at ${[...new Set(events.filter(e => e.kind === 'Fresh').map(key))].sort()} instead of ${want.freshLog.map(x => `${x.round}.${x.pass}`)}`)
  const hasFresh = events.some(e => e.fresh)
  need(!hasFresh || !args.profile || FRESH_REQUIRED[args.profile] > 0, 'a fresh pass ran in a profile that needs none')
  for (const e of events.filter(x => x.kind === 'Fresh')) {
    const again = events.filter(x => x.kind === 'FreshAgain' && key(x) === key(e) && x.name === e.name).length
    need(again === (e.fact.lost ? 1 : 0), `${e.name} was asked ${again} more time(s) in fresh pass ${e.fresh}`)
  }
  for (const e of events.filter(FRESH_REVIEW)) {
    need(e.full && (e.noGit || e.prompt.includes('full-')), `${e.name} did not get the whole diff in fresh pass ${e.fresh}`)
    need(!/(ERROR|WARNING) at \d|\bB\d+\b|earlier|fix round|re-review|already|previous/i.test(e.prompt), `${e.name} was told about earlier work in fresh pass ${e.fresh}`)
  }
  need(!events[0].noGit || !events.some(e => e.kind.startsWith('FreshProbe')), 'a probe ran after a fresh pass outside git')
  for (const x of want.freshLog) {
    const round = events.filter(e => e.pass === x.round - firstRound + 1)
    const probes = freshSettled(round, x.pass)
    need(probes.asked === (probes.asked ? (probes.again ? 2 : 1) : 0), `the probe after fresh pass ${x.pass} ran ${probes.asked} time(s)`)
    const record = (result.history.find(h => h.round === x.round) || { fresh: [] }).fresh[x.pass - 1]
    need(Boolean(record), `history has no record of fresh pass ${x.pass} of round ${x.round}`)
    if (!record) continue
    const kept = {}
    for (const f of x.kept) for (const a of f.authors) kept[a] = (kept[a] || 0) + 1
    const entries = o => Object.entries(o).sort().join(';')
    need(record.clean === x.clean && record.lost.join() === x.lost.join() && entries(record.kept) === entries(kept) && record.added.length === count(x.kept.length), `the record of fresh pass ${x.pass} says ${JSON.stringify(record)} for ${JSON.stringify({ kept, lost: x.lost, clean: x.clean })}`)
  }
}

// In the same context, a worse outcome of one role must never turn a run complete. The order
// comes from the facts. A lost reviewer is the one exception: his findings are gone, so the
// run may complete, but violations() makes sure that the loss is reported.
const GOODNESS = ['fail', 'old', 'env', 'missing', 'none', 'skip', 'pass']
function isBetter(kind, x, y) {
  if (x === y || x.ends || y.ends) return false
  if (kind === 'Vote' || kind === 'FreshVote') return Boolean(x.rejects) && !y.rejects  // a vote that doesn't count helps no more than a rejection
  if (x.lost || y.lost) return false
  if (kind.startsWith('Recheck') || kind.startsWith('FreshProbe')) return Boolean(y.edits || y.miscopied) && !x.edits && !x.miscopied && !x.unusable
  if (kind === 'Loid') return Boolean(x.edits && !x.skips && !x.leaves && (!y.edits || y.skips))
  const counts = g => kind === 'Retry' || OWNER[g] === (kind === 'Again' ? 'Lawliet' : kind)
  const good = (f, g) => GOODNESS.indexOf(f.gates[g] && (counts(g) || isBad(f.gates[g])) ? f.gates[g] : 'pass')
  const raises = f => Object.fromEntries(f.raises.map(([severity, line, words]) => [`${line} ${words}`, severity === 'ERROR' ? 2 : 1]))
  const [rx, ry] = [raises(x), raises(y)]
  return Object.keys(ALL).every(g => good(x, g) >= good(y, g)) && Object.keys(rx).every(l => rx[l] <= (ry[l] || 0)) && (!x.open || Boolean(y.open)) && (!x.held || Boolean(y.held || y.open))
}
function checkMonotonicity(results) {
  let compared = 0
  for (const { steps, facts, status } of results.values()) {
    if (status !== 'complete') continue
    for (let i = 0; i < steps.length; i++) {
      for (const [name, fact] of facts[i].alternatives) {
        if (!isBetter(facts[i].kind, fact, facts[i].fact)) continue
        // The better context may need no vote, so look for it without one too. A retry brings
        // new evidence, so a run with one and a run without one can't be compared.
        const swapped = steps.map((s, j) => (j === i ? [s[0], name] : s))
        const other = results.get(keyOf(swapped)) || results.get(keyOf(swapped.filter(s => !s[0].startsWith('Vote'))))
        if (!other) continue
        compared++
        if (other.status !== 'complete') return { compared, steps, problem: `${steps[i][0]} going from ${name} to ${steps[i][1]} turns ${other.status} into complete` }
      }
    }
  }
  return { compared }
}
const keyOf = steps => steps.map(s => s.join('=')).join(' ')
const stepsOf = events => events.map(e => [`${[e.kind, e.name].filter(Boolean).join(' ')} r${e.round}${e.fresh ? ` p${e.fresh}` : ''}`, e.outcome])
// The facts of an outcome and of its alternatives, in the context of this event.
function factsOf(e, model) {
  const ctx = { name: e.name, gates: e.kind === 'Retry' ? e.asked : ['tests', 'build'], configured: model.configured || ALL }
  const resolve = o => ({ gates: {}, raises: [], ...o, ...(o.facts ? o.facts(ctx) : {}) })
  return { kind: e.kind, fact: e.fact, alternatives: (model.outcomes[e.kind] || []).filter(n => n !== e.outcome).map(n => [n, resolve(OUTCOMES[e.kind][n])]) }
}

// ---------- models ----------
const names = (kind, ...drop) => Object.keys(OUTCOMES[kind]).filter(n => !drop.includes(n))
const launch = over => ({ intent: 'Goal: test', plugin_root: '/plug in', workdir: ROOT, state_file: '/s/state.md', profile: 'standard', ...over })
const PRIOR = [{ severity: 'ERROR', file: 'src/a.ts', line: 30, issue: 'left over', source: 'lawliet' }, { severity: 'WARNING', file: 'verification', line: 0, issue: 'old lint', source: 'checks', gate: 'lint' }]
const TEXT_PRIOR = 'the retry loop never ends'
const SOME_RETRIES = ['ok', 'fail', 'wrongRoot', 'toolMissing', 'lost']
const ONE_ROUND = { extra_round: true, start_round: 0 }
// With extra_round the profile doesn't change the cap, so these models stay as they were by needing no fresh pass.
const ONE_ROUND_FAST = { ...ONE_ROUND, profile: 'fast' }

const AGAIN = ['ok', 'error', 'otherDiff', 'lost']

// Cheap models first, so that most seeded bugs are found early.
const MODELS = [
  { name: 'small: bad news from everyone', single: true, args: launch(ONE_ROUND_FAST),
    outcomes: { 'Probe start': ['ok', 'lost'], Lawliet: ['ok', 'env', 'toolMissing', 'oldFailure'], Alphonse: ['ok', 'wrongRoot', 'notRun', 'env'], Retry: ['ok', 'foreignTool', 'foreignEnv', 'foreignFail'] } },
  { name: 'small: a lost reviewer, two rounds', args: launch({ codex: true }), outcomes: { Lawliet: ['ok', 'error', 'lost'], Codex: ['ok', 'error', 'otherLine', 'lost', 'blockedInfoOnly'] } },
  ...[[], ['security']].map(panel => ({ name: `small: one mistake${panel.length ? ', panel' : ''}`, args: launch({ panel, codex: true, profile: 'fast' }), slips: 1,
    outcomes: Object.fromEntries(Object.entries(SLIPS).map(([kind, slips]) => [kind, ['ok', ...slips]])) })),
  { name: 'small: reviews that do not count, three rounds', compose: true, args: launch({ panel: ['security'] }),
    outcomes: { Lawliet: ['ok', 'error', 'otherDiff', 'notRunNeedsChanges', 'testsNotRunNeedsChanges'], Again: ['ok', 'otherDiff'], Lens: ['ok', 'warning', 'lost'], Alphonse: ['ok', 'fail', 'failedNotRun'], Retry: ['ok', 'notRun'] } },
  { name: 'small: the same words twice', compose: true, args: launch({ profile: 'fast', codex: true }),
    outcomes: { Loid: ['ok', 'idle', 'skipped'], Lawliet: ['ok', 'infoAndError', 'sameWarning', 'likeCodex', 'otherDiffInfo'], Again: ['ok', 'infoAndError', 'sameWarning'], Codex: ['ok', 'error'] } },
  { name: 'small: files change while the checks run', compose: true, relaunches: 1, args: launch({ profile: 'fast', panel: ['security'] }),
    outcomes: { 'Probe start': ['ok', 'userEdited'], Loid: ['ok', 'idle', 'escalation'], Recheck: names('Recheck'), Recheck2: names('Recheck'), Lawliet: ['ok', 'error'], Alphonse: ['ok', 'okWrites', 'fail', 'failWrites'] } },
  { name: 'small: Codex requested only', relaunches: 1, args: launch({ profile: 'fast', codex_requested: true }), outcomes: { Loid: ['ok', 'escalation'], Lawliet: ['ok', 'error'] } },
  { name: 'probes and Loid', compose: true, args: launch({ codex: true, panel: ['security'], prior_findings: PRIOR, prior_tree: treeOf(0) }),
    outcomes: { 'Probe start': names('Probe start'), Probe: names('Probe'), Recheck: ['ok', 'changed', 'lost'], Recheck2: ['ok', 'lost'], Loid: names('Loid'), Lawliet: ['ok', 'lost'], Alphonse: ['ok', 'fail', 'wrongRoot'], Retry: ['ok', 'wrongRoot'] } },
  { name: 'first launch, Loid', args: launch({ profile: 'fast' }), outcomes: { Loid: names('Loid'), Lawliet: ['ok', 'error'] } },
  { name: 'one round, Lawliet asked again', single: true, args: launch(ONE_ROUND_FAST),
    outcomes: { Lawliet: ['ok', 'otherDiff', 'readInPart', 'otherDiffError', 'otherDiffMismatch', 'otherDiffLint', 'otherDiffNotRun', 'otherDiffUncited', 'wrongRootFailed'], Again: names('Lawliet', 'foreignPass'), Alphonse: ['ok', 'fail', 'notRun', 'contradiction'], Retry: ['ok', 'fail'] } },
  { name: 'one round, project without checks', single: true, configured: { tests: false, types: false, lint: false, build: false }, args: launch(ONE_ROUND_FAST),
    outcomes: { Lawliet: names('Lawliet', 'threw', 'twoErrors', 'noTarget', 'wrongRootPath', 'staleBefore'), Alphonse: names('Alphonse', 'threw', 'noTarget', 'wrongRootPath', 'staleBefore'), Retry: ['ok', 'nothingConfigured', 'notConfigured', 'fail', 'lost'], Again: ['ok'] } },
  { name: 'one round, panel of one', single: true, args: launch({ panel: ['security'], codex: true, ...ONE_ROUND_FAST }),
    outcomes: { Lawliet: ['ok', 'error', 'warning', 'twoErrors', 'mismatch', 'otherDiffError', 'fail'], Alphonse: ['ok', 'fail', 'oldFailure', 'wrongRoot'], Codex: ['ok', 'error', 'warning', 'timeout'], Lens: names('Lens'), Vote: names('Vote'), Again: ['ok', 'error'], Retry: ['ok', 'lost'] } },
  { name: 'one round, panel of three', single: true, args: launch({ panel: ['correctness', 'security', 'tests'], ...ONE_ROUND_FAST }),
    outcomes: { Lawliet: ['ok', 'error', 'warning'], Lens: ['ok', 'error', 'warning', 'lost'], Vote: ['accept', 'reject', 'lost'], Alphonse: ['ok', 'fail'] } },
  // The fresh re-review: every outcome of one pass, then passes composed over several rounds.
  { name: 'rounds, standard, panel of one, fresh passes', compose: true, args: launch({ profile: 'standard', panel: ['security'] }),
    outcomes: { Fresh: ['ok', 'okWrites', 'error', 'warning', 'lost', 'uncited', 'mismatch', 'otherDiffError'], FreshAgain: ['ok', 'lost'], FreshVote: ['accept', 'reject'] } },
  { name: 'rounds, standard, fresh findings and the extra round', compose: true, args: launch({ profile: 'standard' }),
    outcomes: { Lawliet: ['ok', 'error', 'twoErrors'], Fresh: ['ok', 'error', 'twoErrors'] } },
  { name: 'rounds, thorough, fresh passes, no panel', compose: true, args: launch({ profile: 'thorough' }),
    outcomes: { Loid: ['ok', 'skipped'], Fresh: ['ok', 'error', 'lost'], FreshAgain: ['ok', 'lost'] } },
  { name: 'relaunch after capped, standard, no panel', compose: true, relaunches: 1, args: launch({ profile: 'standard' }),
    outcomes: { Loid: ['ok', 'idle'], Lawliet: ['ok', 'error'], Fresh: ['ok', 'error'] } },
  // One fix round with wide outcome sets, then longer runs with the outcomes that steer the loop.
  { name: 'rounds, fast, Codex, no panel', compose: true, args: launch({ profile: 'fast', codex: true }),
    outcomes: { Loid: ['ok', 'idle', 'skipped', 'doneAndSkipped', 'escalation'], Lawliet: ['ok', 'error', 'twoErrors', 'warning', 'mismatch', 'otherDiff'], Again: AGAIN, Alphonse: ['ok', 'fail', 'wrongRootFailed', 'oldFailure'], Codex: ['ok', 'error', 'timeoutApproved'], Retry: ['ok', 'fail', 'wrongRoot'] } },
  { name: 'rounds, fast, panel', compose: true, args: launch({ profile: 'fast', panel: ['security'] }),
    outcomes: { Loid: ['ok', 'skipped'], Lawliet: ['ok', 'error', 'twoErrors'], Alphonse: ['ok', 'fail', 'wrongRootFailed'], Lens: ['ok', 'error', 'warning', 'lost'], Vote: ['accept', 'reject', 'lost'], Retry: ['ok', 'wrongRoot'] } },
  ...[0, 1].map(fix_rounds => ({ name: `rounds, fix_rounds ${fix_rounds}`, compose: true, args: launch({ profile: 'standard', fix_rounds }),
    outcomes: { Lawliet: ['ok', 'error', 'twoErrors'], Alphonse: ['ok', 'fail'] } })),
  ...['standard', 'thorough'].flatMap(profile => [
    { name: `rounds, ${profile}, Codex, no panel`, full: profile === 'thorough', compose: true, args: launch({ profile, codex: true }),
      outcomes: { Loid: ['ok', 'idle', 'skipped'], Lawliet: ['ok', 'error', 'twoErrors'], Alphonse: ['ok', 'fail', 'contradiction'], Codex: ['ok', 'error', 'otherLine', 'timeoutApproved'], Retry: ['ok', 'wrongRoot'] } },
    { name: `rounds, ${profile}, panel`, full: profile === 'thorough', compose: true, args: launch({ profile, panel: ['security'] }),
      outcomes: { Lawliet: ['ok', 'error', 'twoErrors'], Alphonse: ['ok', 'fail', 'wrongRoot'], Lens: ['ok', 'error', 'warning', 'lost'], Vote: ['accept', 'reject'] } },
  ]),
  // Chains: each launch gets what the one before returned, with and without its tree.
  ...[{}, { withTree: false }].map(how => ({ name: `relaunches${how.withTree === false ? ' without prior_tree' : ''}`, ...how, compose: true, relaunches: 2, args: launch({ profile: 'fast', codex: true, codex_requested: true }),
    outcomes: { 'Probe start': ['ok', 'userEdited'], Loid: ['ok', 'idle', 'skipped', 'escalation', 'escalationAfterEdits', 'planItemSkipped'], Lawliet: ['ok', 'error'], Alphonse: ['ok', 'fail', 'env'], Codex: ['ok', 'error'] } })),
  { name: 'relaunches with a panel', compose: true, relaunches: 2, args: launch({ profile: 'fast', panel: ['security'] }),
    outcomes: { Loid: ['ok', 'idle', 'escalation'], Lawliet: ['ok', 'error', 'otherDiff'], Again: ['ok', 'otherDiff'], Alphonse: ['ok', 'fail'], Lens: ['ok', 'warning'], Vote: ['accept', 'reject'] } },
  ...[1, 2, 3].map(start => ({ name: `relaunch at round ${start}`, compose: true, args: launch({ start_round: start, codex_requested: true, prior_findings: PRIOR, prior_tree: treeOf(0), prior_degraded: ['round 0: security — lens failed'] }),
    outcomes: { Loid: names('Loid', 'threw'), Lawliet: ['ok', 'error', 'twoErrors', 'lost'], Alphonse: ['ok', 'fail', 'env', 'wrongRootFailed'], Retry: SOME_RETRIES } })),
  { name: 'small: findings without prior_tree', args: launch({ start_round: 1, prior_findings: PRIOR }), outcomes: { 'Probe start': names('Probe start'), Loid: ['ok', 'idle'] } },
  { name: 'relaunch with findings as text', args: launch({ start_round: 1, prior_findings: TEXT_PRIOR, prior_tree: treeOf(0) }), outcomes: { Loid: names('Loid'), Lawliet: ['ok', 'error'] } },
  { name: 'one round, every Codex outcome', single: true, args: launch({ codex: true, ...ONE_ROUND_FAST }),
    outcomes: { Lawliet: ['ok', 'error', 'mismatch', 'fail', 'toolMissing', 'lost'], Alphonse: ['ok', 'fail', 'notRun', 'oldFailure'], Codex: names('Codex'), Retry: ['ok', 'fail', 'lost'] } },
  { name: 'one round, every check outcome', single: true, args: launch(ONE_ROUND_FAST),
    outcomes: { Lawliet: names('Lawliet'), Alphonse: names('Alphonse'), Retry: names('Retry'), Again: ['ok'] } },
  // The widest model of the fresh passes goes last, so that a bug found elsewhere doesn't pay for it.
  { name: 'one round, panel of one, every Fresh outcome', single: true, args: launch({ panel: ['security'], ...ONE_ROUND, profile: 'standard' }),
    outcomes: { Fresh: names('Fresh'), FreshAgain: ['ok', 'error', 'otherDiff', 'lost'], FreshVote: ['accept', 'reject', 'lost'], FreshProbe: names('Recheck'), FreshProbe2: ['ok', 'lost'] } },
  { name: 'one round, every check outcome with Codex', full: true, single: true, args: launch({ codex: true, ...ONE_ROUND_FAST }),
    outcomes: { Lawliet: names('Lawliet'), Alphonse: names('Alphonse'), Codex: ['ok', 'error', 'timeout', 'blockedInfoOnly'], Retry: names('Retry'), Again: ['ok'] } },
]

const unhealthy = steps => steps.filter(s => !['ok', 'accept'].includes(s[1])).length
const shorter = (a, b) => (!a ? b : !b ? a : (unhealthy(b.steps) - unhealthy(a.steps) || b.steps.length - a.steps.length) < 0 ? b : a)

// Explore one model; firstOnly stops at the first violation, which is enough for a seeded bug.
async function checkModel(source, model, firstOnly, limit) {
  const results = new Map()
  let best = null
  const report = (problem, steps) => { best = shorter(best, { problem, model: model.name, steps }) }
  const { paths, states } = await explore(compile(source), model, outcome => {
    const events = outcome.launches.flatMap(l => l.events)
    const steps = stepsOf(events)
    const found = violations(outcome, model)
    if (found.length) report(found[0], steps)
    if (model.single && !outcome.error) {
      const { status } = outcome.launches[0].result
      results.set(keyOf(steps), { steps, status, facts: status === 'complete' ? events.map(e => factsOf(e, model)) : null })
    }
    return !(firstOnly && best)
  }, limit)
  const { compared, problem, steps } = best && firstOnly ? {} : checkMonotonicity(results)
  if (problem) report(problem, steps)
  return { paths, states, compared, best }
}

// Jobs are { source, models (indexes), firstOnly }; each runs in a worker, at most four at a time (MODEL_CHECK_WORKERS overrides).
async function runJobs(jobs, onDone) {
  let next = 0
  const loop = async () => {
    while (next < jobs.length) {
      const job = jobs[next++]
      const result = await new Promise((resolve, reject) => {
        const worker = new Worker(__filename, { workerData: job })
        worker.once('message', resolve)
        worker.once('error', reject)
      })
      onDone(job, result)
    }
  }
  const workers = Number(process.env.MODEL_CHECK_WORKERS) || Math.min(Math.max(os.cpus().length - 1, 1), 4)
  await Promise.all(Array.from({ length: workers }, loop))
}
async function workerMain({ source, models, firstOnly }) {
  let sum = { paths: 0, best: null }
  // A seeded bug usually shows early in some model, so look briefly at each before searching them all.
  for (const limit of firstOnly ? [200, 2000, Infinity] : [Infinity]) {
    for (const i of models) {
      const r = await checkModel(source, MODELS[i], firstOnly, limit)
      sum = { ...r, paths: sum.paths + r.paths, best: shorter(sum.best, r.best) }
      if (firstOnly && sum.best) return parentPort.postMessage(sum)
    }
  }
  return parentPort.postMessage(sum)
}

// ---------- seeded bugs: the check must find each of these ----------
const SEEDED = [
  ['a wrong root counts as evidence', 'if (target.root !== probe.root || target.root_id !== probe.root_id) return', 'if (false) return'],
  ['files changed during the checks count as reviewed', 'if (target.reviewed_after !== probe.reviewed_id) return', 'if (false) return'],
  ['an environment block passes', "return { state: 'env', reason: text(check.env_signature) }", "return { state: 'pass', reason: '' }"],
  ['the best of several results counts', 'STATE_ORDER.indexOf(b.state) < STATE_ORDER.indexOf(a.state)', 'STATE_ORDER.indexOf(b.state) > STATE_ORDER.indexOf(a.state)'],
  ['a retry overwrites earlier bad news', 'return mergeGates(kept, retryGates)', 'return { ...kept, ...retryGates }'],
  ['an environment block needs no signature', 'if (!command || !text(check.env_signature)) return', 'if (!command) return'],
  ['a missing test count is not mentioned', "'test count not reported' : ''", "'' : ''"],
  ['passed without a command counts', 'if (!command || !exited) return', 'if (false) return'],
  ['a non-zero exit is ignored', 'if (exited && check.exit_code !== 0) return', 'if (false) return'],
  ['the overall verdict is ignored', "'overall' in report && !explains(", 'false && !explains('],
  ['a missing answer explains FAILED', "if (verdict === 'FAILED') return", 'if (false) return'],
  ['a contradicting verdict costs one gate only', 'distrust(gates, owned, `overall', 'distrust(gates, owned.slice(0, 1), `overall'],
  ['old failures are sent to Loid', "return { ...result, state: 'preexisting', reason", "return { ...result, issues: ['old'], state: 'fail', reason"],
  ['an old failure hides a new one', 'if (failures.length && failed.length <= failures.length)', 'if (failures.length)'],
  ['an environment block listed as a failure goes to Loid', 'const failures = couldNotRun ? [] :', 'const failures ='],
  ['missing evidence completes', "gatesIn(gates, 'none').length || GATES.some(g => !gates[g])", 'false'],
  ['a review of another diff completes', "reviewGap = unread ? 'no_review' :", 'reviewGap ='],
  ['tests that did not run explain his objection', "const heldBy = reply => (explains(", "const heldBy = reply => (list(reply.checks).some(c => c.gate === 'tests' && c.status === 'not_run') || explains("],
  ['an objection without evidence is not asked again', ' || (heldBy(first) && targetProblem(first.target, probe))', ''],
  ['an objection without evidence goes to Loid', "(heldBy(reply) ? '' : uncited(reply))", "(heldBy(reply) && !targetProblem(reply.target, probe) ? '' : uncited(reply))"],
  ['the first attempt can hold an objection', "heldWords = lawliet ? heldBy(lawliet) : ''", "heldWords = replies.map(heldBy).filter(Boolean).join(' / ')"],
  ['an idle fix round is repeated', 'const idle = unchanged && given.length > 0', 'const idle = false'],
  ['a lost probe after the checks is not asked again', "['Probe after', 'Probe after again']", "['Probe after']"],
  ['an unanswered objection completes', "heldWords ? 'objection' : ''", "''"],
  ['an unanswered objection counts as a review', 'unread || (heldWords && ', 'unread || (false && '],
  ['a merge keeps the first severity', 'SEVERITY_RANK[b.severity] > SEVERITY_RANK[a.severity] ? b.severity : a.severity', 'a.severity'],
  ['a merge keeps the first source', "[...a.source.split('+'), ...b.source.split('+')]", "a.source.split('+')"],
  ['files that the checks write count as a fix', 'judgedTree = now.tree', "judgedTree = probe.tree || ''"],
  ['files edited after the review are accepted', 'if (now.changed) gates', 'if (now.problem) gates'],
  ['a lost probe after the checks is ignored', 'if (now.problem) return', 'if (false) return'],
  ['a diff from another base is accepted', 'if (base && !sameTree(p.base, base))', 'if (false)'],
  ['a round that never began is counted', 'let currentRound = START_ROUND', 'let currentRound = FIRST_ROUND'],
  ['a review that stopped halfway counts', ' || reply.end_id !== scope.end', ''],
  ['a wrong scope_id is not asked again', 'first && (scopeMismatch(first, scope) || ', 'first && ('],
  ['findings of the first attempt are dropped', 'const law = replies.map(readLawliet)', 'const law = replies.slice(-1).map(readLawliet)'],
  ['failed checks of the first attempt are dropped', 'for (const early of replies.slice(0, -1))', 'for (const early of [])'],
  ['skipped findings are forgotten', 'unchanged ? given : unresolved(given, loid.items)', 'unchanged ? given : []'],
  ['done and skipped counts as done', "answers.some(i => i.status !== 'done')", "!answers.some(i => i.status === 'done')"],
  ['findings close although no file changed', 'unchanged ? given : unresolved(given, loid.items)', 'unresolved(given, loid.items)'],
  ['only review findings stay open without a change', 'unchanged ? given : unresolved(given, loid.items)', "given.filter(f => unresolved(given, loid.items).includes(f) || (unchanged && f.source !== 'checks'))"],
  ['the first round of a relaunch is exempt', 'const unchanged = sameTree(', 'const unchanged = !isFirst && sameTree('],
  ['findings without prior_tree are accepted', 'if (probe.git && toFix.length && !judgedTree)', 'if (false)'],
  ['prior_tree is ignored', 'judgedTree = judgedTree || probe.tree', 'judgedTree = probe.tree'],
  ['an intent mismatch is ignored', 'const objection = text(reply.intent_mismatch) || (', 'const objection = ('],
  ['half the votes drop an ERROR', '? rejects * 2 > size', '? rejects * 2 >= size'],
  ['only cast votes are counted', 'const size = eligible.length + candidate.authors.length - 1', 'const size = cast.length'],
  ['a second author makes a finding easier to drop', 'eligible.length + candidate.authors.length - 1', 'eligible.length'],
  ['a voter that contradicts itself rejects', "mine.find(v => v.vote !== 'REJECT') || mine[0]", 'mine[0]'],
  ['a Codex timeout counts as a review', 'if (text(reply.skip_reason)) return reject', 'if (false) return reject'],
  ['BLOCKED with only an INFO counts as a review', ": reply.verdict !== 'APPROVED' && !findings.some(isBlocking) ?", ": reply.verdict !== 'APPROVED' && !findings.length ?"],
  ['extra rounds are unlimited', "progress && !extraUsed && !userExtra ? 'extra'", "progress ? 'extra'"],
  ['the loop never ends', 'if (round < limit) return', 'if (true) return'],
  ['rounds run past the cap', 'if (round < limit) return', 'if (round < limit + 2) return'],
  ['fix_rounds is ignored', 'A.fix_rounds ?? MAX_FIX_ROUNDS[PROFILE]', 'MAX_FIX_ROUNDS[PROFILE]'],
  ['a limit the caller set gets the extra round', 'let extraUsed = A.fix_rounds != null', 'let extraUsed = false'],
  ['a user-approved round is not counted', '(USER_EXTRA ? 1 : 0)', '0'],
  ['a lost reviewer is not reported', 'degraded.push(`round ${round}: ${reviewer} — ${why}`)', ''],
  ['a lost reviewer later gets only the fix diff', 'sameTree(reviewedUpTo.get(reviewer), fixBase)', '!sameTree(judgedTree, A.prior_tree || reviewBase)'],
  ['one valid review lasts for all later rounds', 'sameTree(reviewedUpTo.get(reviewer), fixBase)', 'reviewedUpTo.has(reviewer)'],
  ['a settled note survives the relaunch', '.filter(n => !isSettled(n))', ''],
  ['Loid in another directory is accepted', ') !== before.root) {', ") === 'never') {"],
  ['a filled-in escalation under done is ignored', ' || /<escalation\\b/.test(text(loid.escalation))', ''],
  ['a thrown dispatch crashes the run', 'try { return (await agent(prompt, options)) || null }', 'if (options) return (await agent(prompt, options)) || null\n  try {}'],
  ['Codex repeats keep looping', "citations(open) === citations(previous.open)) return 'stop'", "false) return 'stop'"],
  ['any two Codex findings count as a repeat', ' && citations(open) === citations(previous.open)', ''],
  ['a requested Codex review is dropped silently', 'if (A.codex_requested === true && !A.codex) {', 'if (false) {'],
  // The fresh re-review
  ['a clean first round completes', 'fast: 0, standard: 1,', 'fast: 0, standard: 0,'],
  ['one fresh pass is enough in thorough', 'thorough: 2 }', 'thorough: 1 }'],
  ['clean passes survive a pass that found something', 'fresh.record.clean ? freshClean + 1 : 0', 'fresh.record.clean ? freshClean + 1 : freshClean'],
  ['a file that changed outside the review during a fresh pass is not mentioned', '!fresh.now.changed && !sameTree(fresh.now.tree, judgedTree)', 'false'],
  ['what only the panel found in a fresh pass is not reported as such', 'brief(fresh.kept.filter(fromPanel))', '[]'],
  ['a lost reviewer counts as a clean pass', 'if (fresh.lost.length) return', 'if (fresh.lost.length) freshClean = FRESH_NEEDED; else if (false) return'],
  ['a lost fresh reviewer is not asked again', 'if (!problem) return { replies: [first], lost: false }', 'if (true) return { replies: [first], lost: Boolean(problem) }'],
  ['a fresh review of another diff counts', ": scopeMismatch(reply, scope) || (lawliet", ': (lawliet'],
  ['findings of a fresh pass are dropped', 'fresh.kept.map(withId)', '[].map(withId)'],
  ['findings of a first, invalid fresh attempt are dropped', 'for (const reply of answer.replies) {', 'for (const reply of answer.replies.slice(-1)) {'],
  ['a fresh objection without a citation is dropped', ' || cap(uncited(reply), 1500)', " || ''"],
  ['files changed during a fresh pass are accepted', 'if (fresh.now.changed) return', 'if (fresh.now.changed) freshClean = FRESH_NEEDED; else if (false) return'],
  ['good results survive files changed during a fresh pass', 'if (fresh.now.changed) gates = distrust(', 'if (false) gates = distrust('],
  ['a lost probe after a fresh pass is ignored', 'if (fresh.now.problem) return', 'if (false) return'],
  ['an edit during a fresh pass counts as a fix', 'judgedTree = fresh.now.tree', "judgedTree = probe.tree || ''"],
  ['a fresh finding earns the extra round', 'previous: fromFresh ? null : previousRound', 'previous: previousRound'],
  ['the next round compares with the findings before the fresh pass', 'previousRound = { open }', 'previousRound = { open: fromFresh ? [] : open }'],
  ['a fresh pass reads only the fix', 'const scope = fullScope()\n  const lawliet', 'const scope = probe.git ? { path: probe.fix_diff_path, id: probe.fix_scope_id, end: probe.fix_end_id, fixOnly: true } : fullScope()\n  const lawliet'],
  ['a fresh pass runs although evidence is missing', 'while (!open.length && !gap && freshClean', 'while (!open.length && freshClean'],
  ['the fresh findings are not counted', 'freshAdded += fresh.kept.length', 'freshAdded += 0'],
]

async function main() {
  const t0 = process.hrtime.bigint()
  const at = process.argv.indexOf('--source')
  const source = fs.readFileSync(at > 0 ? process.argv[at + 1] : WORKFLOW, 'utf8')
  const full = process.argv.includes('--full')
  const chosen = MODELS.map((model, i) => ({ source, models: [i], model })).filter(j => full || !j.model.full)
  const quick = MODELS.map((m, i) => i).filter(i => !MODELS[i].full)
  console.log(`model check: implement-review-verify (${full ? 'full' : 'quick; --full adds the slow combinations'})`)
  let best = null
  let total = 0
  await runJobs(chosen, ({ model }, r) => {
    best = shorter(best, r.best)
    total += r.paths
    console.log(`  ${model.name}: ${r.paths} paths${r.states ? `, ${r.states} round states` : ''}${r.compared ? `, ${r.compared} comparisons` : ''}`)
  })
  if (best) {
    console.log(`✗ ${best.problem}\n  model: ${best.model}\n  shortest counterexample (${unhealthy(best.steps)} unhealthy outcome(s)):`)
    for (const [who, outcome] of best.steps) console.log(`    ${who}: ${outcome}`)
    process.exit(1)
  }
  console.log(`✓ ${total} paths, every invariant holds`)
  let missed = 0
  const jobs = []
  for (const [bug, from, to] of SEEDED) {
    if (source.split(from).length !== 2) { missed++; console.log(`✗ seeded bug "${bug}" no longer applies: update its pattern`); continue }
    jobs.push({ bug, source: source.replace(from, () => to), models: quick, firstOnly: true })
  }
  await runJobs(jobs, ({ bug }, found) => {
    if (!found.best) missed++
    console.log(found.best ? `  caught "${bug}" (${found.best.problem})` : `✗ seeded bug "${bug}" was not caught`)
  })
  console.log(`${missed ? '✗' : '✓'} ${SEEDED.length - missed} of ${SEEDED.length} seeded bugs caught`)
  console.log(`  ${Number((process.hrtime.bigint() - t0) / 1000000n) / 1000}s`)
  process.exit(missed ? 1 : 0)
}

module.exports = {
  WORKFLOW, SEEDED, compile, stateOf, recheckReply, parallel, pureFunctions, relaunchArgs, launch, ROOT, ROOT_ID, ALL, hex, treeOf, reviewedOf, idsOf, MERGE_BASE,
  probeReply, noGitReply, target, passed, failedCheck, envBlocked, toolMissing, notConfigured, covered, finding, loidReply, lawlietReply, alphonseReply, panelReply, codexReply, idsIn,
}
if (!isMainThread && workerData && workerData.models) workerMain(workerData)
else if (require.main === module) main().catch(e => { console.error(e); process.exit(1) })
