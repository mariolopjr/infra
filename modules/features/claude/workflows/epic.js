export const meta = {
  name: 'epic',
  description: 'Build one epic: its tasks in order, what can go again, a cold review, the fixes, and the check of the fixes',
  phases: [{ title: 'Build' }, { title: 'Simplify' }, { title: 'Review' }, { title: 'Fix' }],
}
// args: { epic: id, tasks: [{ id, agent }], fixer: agent }
// Ends early when an agent is STUCK: the design is the caller's. Call it again with the tasks that are left
const says = (word, reply) => !reply ? word === 'STUCK' : reply.trimStart().startsWith(word)
const built = []
let last = 'nothing'
for (const { id, agent: agentType } of args.tasks) {
  last = await agent(`Build ${id}. Before you: ${last}`, { agentType, label: id, phase: 'Build' })
  if (says('STUCK', last)) return { stuck: id, reply: last, built }
  built.push(last)
}
if (built.length) {
  const cut = await agent(`Simplify epic ${args.epic}: the commits of main..HEAD`, { agentType: args.fixer, label: 'simplify', phase: 'Simplify' })
  if (says('STUCK', cut)) return { stuck: 'simplify', reply: cut, built }
}
let reply = await agent(`Review epic ${args.epic}: the commits of main..HEAD`, { agentType: 'reviewer', label: 'review', phase: 'Review' })
for (const agentType of [args.fixer, 'coder-high']) {
  if (!says('FINDINGS', reply)) break
  const fixed = await agent(`Fix for epic ${args.epic}: ${reply}\n\nWhat the coders left open:\n\n${built.join('\n\n')}`, { agentType, label: 'fix', phase: 'Fix' })
  if (says('STUCK', fixed)) return { stuck: 'fix', reply: fixed, built }
  reply = await agent(`Check the fixes for epic ${args.epic}: ${fixed}\n\nThe findings were: ${reply}`, { agentType: 'reviewer', label: 'check', phase: 'Fix' })
}
return { reply, built }
