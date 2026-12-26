// Private, same-instance Matrix gateway. Only the homeserver may reach this endpoint.
import { createServer } from 'node:http'
import { connect } from 'node:http2'
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { pathToFileURL } from 'node:url'

export function summary(event, user) {
  const content = event.content?.['m.new_content'] ?? event.content
  if (!content || event.sender === user || event.type !== 'm.room.message') return
  const approval = content['org.agentteams.approval']
  if (approval) return approval.status === 'pending' ? '有一项审批待处理' : undefined
  const blocks = content['org.agentteams.run']?.blocks
  if (Array.isArray(blocks) && blocks.some(b => b?.type === 'confirmation' &&
      (!b.status || b.status === 'pending') && (!b.requested_of || b.requested_of === user))) return '助手在等你回答'
  if (content['org.agentteams.assistant_reminder']?.recipient === user) return '有一条助手提醒'
  const status = content['com.agentteams.execution']?.status
  if (status === 'failed') return '执行失败，请查看'
  if (status === 'completed') return '执行已完成'
  if (content['org.agentteams.task_artifact']?.kind === 'output') return '任务有新交付'
  const mentions = content['m.mentions']?.user_ids
  if (Array.isArray(mentions) && mentions.includes(user)) return '有人提到了你'
}

export async function notify(event, bundle, send) {
  const rejected = []
  if (!event?.event_id || !event.room_id || !Array.isArray(event.devices)) return { rejected }
  for (const device of event.devices) {
    if (device.app_id !== bundle) continue
    const token = device.pushkey
    const user = device.data?.recipient
    if (!user || !/^[a-f0-9]{32,256}$/.test(token)) continue
    const body = summary(event,user)
    if (!body) continue
    const collapse = createHash('sha256').update(event.room_id + '/' + body).digest('hex')
    const status = await send(token,collapse,{
      aps:{alert:{title:'AgentTeams',body},sound:'default'},event_id:event.event_id
    })
    if (status === 410) rejected.push(token)
    else if (status !== 200) throw Error('APNs rejected the notification')
  }
  return { rejected }
}

export function apnsEndpoint(environment = 'sandbox') {
  if (environment === 'sandbox') return 'https://api.sandbox.push.apple.com'
  if (environment === 'production') return 'https://api.push.apple.com'
  throw Error('APNS_ENV must be sandbox or production')
}

function provider(bundle, cert, key, endpoint) {
  let client
  return (token, collapse, payload) => new Promise((resolve,reject) => {
    if (!client || client.closed || client.destroyed) {
      const session = connect(endpoint,{ cert, key })
      session.on('error', () => session.destroy())
      client = session
    }
    const stream = client.request({
      ':method':'POST', ':path':'/3/device/' + token, 'apns-topic':bundle,
      'apns-push-type':'alert','apns-collapse-id':collapse,
      'apns-expiration':String(Math.floor(Date.now()/1000) + 300)
    })
    stream.setTimeout(10000,() => stream.destroy(Error('APNs timeout')))
    stream.on('error',reject)
    stream.on('response', headers => resolve(headers[':status']))
    stream.resume()
    stream.end(JSON.stringify(payload))
  })
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { WATCH_BUNDLE, APNS_CERT, APNS_KEY } = process.env
  if (!WATCH_BUNDLE || !APNS_CERT || !APNS_KEY) throw Error('Set WATCH_BUNDLE, APNS_CERT and APNS_KEY')
  const send = provider(WATCH_BUNDLE,readFileSync(APNS_CERT),readFileSync(APNS_KEY),apnsEndpoint(process.env.APNS_ENV))
  createServer(async (req,res) => {
    if (req.method !== 'POST' || req.url !== '/_matrix/push/v1/notify') return res.writeHead(404).end()
    try {
      const chunks = []
      let length = 0
      for await (const chunk of req) {
        length += chunk.length
        if (length > 512 * 1024) return res.writeHead(413).end()
        chunks.push(chunk)
      }
      const { notification } = JSON.parse(Buffer.concat(chunks).toString())
      const result = await notify(notification,WATCH_BUNDLE,send)
      res.writeHead(200,{'content-type':'application/json'}).end(JSON.stringify(result))
    } catch {
      res.writeHead(502).end()
    }
  }).listen(8916,'127.0.0.1')
}
