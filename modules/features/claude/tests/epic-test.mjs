// The script with made-up agents: who is called in which order, and where it ends
import { readFileSync } from 'node:fs'; import assert from 'node:assert/strict'
const body = readFileSync(new URL('../workflows/epic.js', import.meta.url), 'utf8').replace('export const meta', 'const meta')
const run = async (replies, tasks = ['a', 'b']) => {
  const calls = [], agent = async (p, o) => { calls.push(o.agentType + ':' + o.label); return replies.shift() }
  const out = await new (Object.getPrototypeOf(async () => {}).constructor)('args', 'agent', body)({ epic: 'e', tasks: tasks.map(id => ({ id, agent: 'coder' })), fixer: 'coder' }, agent)
  return [calls.join(' '), out.stuck ?? out.reply]
}
assert.deepEqual(await run(['BUILT a', 'BUILT b', 'CLEAN']), ['coder:a coder:b reviewer:review', 'CLEAN'])
assert.deepEqual(await run(['BUILT a', 'STUCK b']), ['coder:a coder:b', 'b'])
assert.deepEqual(await run([null]), ['coder:a', 'a'])
assert.deepEqual(await run(['BUILT a', 'BUILT b', 'FINDINGS 1', 'FIXED', 'CLEAN']), ['coder:a coder:b reviewer:review coder:fix reviewer:check', 'CLEAN'])
assert.deepEqual(await run(['BUILT a', 'BUILT b', 'FINDINGS 1', 'FIXED', 'FINDINGS 2', 'FIXED', 'FINDINGS 3']), ['coder:a coder:b reviewer:review coder:fix reviewer:check coder-high:fix reviewer:check', 'FINDINGS 3'])
assert.deepEqual(await run(['BUILT a', 'BUILT b', 'FINDINGS 1', 'STUCK']), ['coder:a coder:b reviewer:review coder:fix', 'fix'])
console.log('ok')
