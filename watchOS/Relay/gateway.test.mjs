import { test } from 'node:test'
import assert from 'node:assert/strict'
import { apnsEndpoint, notify } from './gateway.mjs'

test('APNs defaults to sandbox and rejects unknown environments', () => {
  assert.equal(apnsEndpoint(), 'https://api.sandbox.push.apple.com')
  assert.equal(apnsEndpoint('production'), 'https://api.push.apple.com')
  assert.throws(() => apnsEndpoint('prod'), /APNS_ENV/)
})

const device = {pushkey:'a'.repeat(64),app_id:'watch',data:{recipient:'@alice:example'}}
const event = {event_id:'$event',room_id:'!room',sender:'@bot:example',type:'m.room.message',devices:[device]}

test('only relevant events generate a generic alert with an opaque reference',async () => {
  for (const content of [
    {'org.agentteams.approval':{status:'pending'}},
    {'org.agentteams.run':{blocks:[{type:'confirmation'}]}},
    {'org.agentteams.assistant_reminder':{recipient:device.data.recipient}},
    {'com.agentteams.execution':{status:'completed'}},
    {'com.agentteams.execution':{status:'failed'}},
    {'m.mentions':{user_ids:[device.data.recipient]}}
  ]) {
    let sent = 0
    await notify({...event,content:{...content,body:'private message'}},'watch',async (token,key,body) => {
      assert.equal(token,device.pushkey)
      assert.equal(key.length,64)
      assert.equal(body.event_id,event.event_id)
      assert.doesNotMatch(JSON.stringify(body),/private|alice|!room|@bot/)
      sent++
      return 200
    })
    assert.equal(sent,1)
  }
})

test('silence ordinary conversation, progress and other recipients', async () => {
  for (const content of [{body:'plain'},{'org.agentteams.approval':{status:'approved'}},
    {'org.agentteams.run':{blocks:[{type:'confirmation',requested_of:'@other:example'}]}},
    {'com.agentteams.execution':{status:'running'}}]) {
    await notify({...event,content},'watch',assert.fail)
  }
})

test('unregistered tokens are removed; temporary failures are retried by Matrix',async () => {
  const msg = {...event,content:{'org.agentteams.approval':{status:'pending'}}}
  assert.deepEqual(await notify(msg,'watch',async () => 410),{rejected:[device.pushkey]})
  await assert.rejects(notify(msg,'watch',async () => 503))
})
