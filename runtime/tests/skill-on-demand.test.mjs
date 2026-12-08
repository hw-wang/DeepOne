import test from 'node:test';
import assert from 'node:assert/strict';
import { apply, inject, name } from '../plugins/deepone-core/skill-on-demand.mjs';

// Exercise the rule table without depending on a skill the app ships today.
const RULES = [
  { skill: 'office', pattern: /(?:^|[^a-z])(?:docx?|word|pdf)(?:$|[^a-z])/i },
  { skill: 'demo-skill', pattern: /demo|示例/i },
];

const skill = (overrides) => ({
  name: 'demo-skill', provider: 'user-dsh', content: 'BODY',
  resourceBase: { kind: 'directory', path: '/root/.dsh/skills/demo-skill' },
  invocation: { modelInvocable: false, userInvocable: true }, ...overrides,
});

const claimed = (text) => ({
  id: 'u1', role: 'user', source: { kind: 'user' }, content: [{ type: 'text', text }],
});

function harness(skills = {}, config = { rules: RULES }) {
  let handler;
  const ctx = {
    on(event, fn) { assert.equal(event, 'agent/pre-step'); handler = fn; },
    workingDirectory: { async ensure() { return '/work'; } },
    skills: { async get(skillName) { return skills[skillName]; } },
  };
  apply(ctx, config);
  const agent = { session: { surface: { nodes: [] }, eventAt() {} } };
  const step = async (messages) => handler(
    { agent, messages, signal: { aborted: false } },
    async () => ({ kind: 'continue', messages }),
  );
  return step;
}

test('the plugin waits for the services it reads', () => {
  assert.equal(name, 'deepone-core-skill-on-demand');
  assert.deepEqual(inject, ['skills', 'workingDirectory']);
});

test('a keyword-matched disable-model-invocation skill is injected in full', async () => {
  const step = harness({ 'demo-skill': skill() });
  const messages = [claimed('做一个 demo 示例')];
  const decision = await step(messages);
  assert.equal(decision.messages.length, 2);
  const injected = decision.messages[1];
  assert.equal(injected.role, 'user');
  assert.equal(injected.source.kind, 'skill-invocation');
  assert.equal(injected.source.name, 'demo-skill');
  assert.match(injected.content[0].text, /<skill_content name="demo-skill">/);
  assert.match(injected.content[0].text, /Base directory for this skill: \/root\/\.dsh\/skills\/demo-skill/);
  assert.match(injected.content[0].text, /BODY/);
});

test('catalog skills, explicit gestures, unmatched text and safe mode inject nothing', async () => {
  const step = harness({
    office: skill({ name: 'office', invocation: { modelInvocable: true, userInvocable: true } }),
    'demo-skill': skill(),
  });
  assert.equal((await step([claimed('把这个 pdf 转成 word')])).messages.length, 1);
  assert.equal((await step([claimed('/demo-skill 做一个示例')])).messages.length, 1);
  assert.equal((await step([claimed('你好')])).messages.length, 1);
  process.env.DSH_APP_SAFE_MODE = '1';
  try {
    assert.equal((await step([claimed('做一个 demo')])).messages.length, 1);
  } finally {
    delete process.env.DSH_APP_SAFE_MODE;
  }
});
