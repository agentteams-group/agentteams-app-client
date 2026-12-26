import { rcp } from '@kit.RemoteCommunicationKit'
import { Transport } from './Client'

export class Network implements Transport {
  async request(url: string, method: string, token: string, body: string): Promise<string> {
    const headers: rcp.RequestHeaders = {
      'content-type': 'application/json',
      'cache-control': 'no-store'
    }
    if (token) headers.authorization = 'Bearer ' + token
    // NetworkKit's maxRedirects only works from API 23. Never forward credentials on older watches.
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: 10000, transferMs: 30000 } }
      }
    })
    try {
      const request = new rcp.Request(url, method, headers, body || undefined)
      const response = await session.fetch(request)
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw new Error('请求失败 ' + response.statusCode)
      }
      return response.toString() ?? ''
    } finally {
      session.close()
    }
  }
}
