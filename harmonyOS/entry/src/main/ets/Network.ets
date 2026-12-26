import { http } from '@kit.NetworkKit'
import { Transport } from './Client'

export class Network implements Transport {
  async request(url: string, method: string, token: string, body: string): Promise<string> {
    const request = http.createHttp()
    const headers: Record<string, string> = { 'Content-Type': 'application/json' }
    if (token) headers['Authorization'] = 'Bearer ' + token
    const options: http.HttpRequestOptions = {
      method: method === 'GET' ? http.RequestMethod.GET :
        (method === 'PUT' ? http.RequestMethod.PUT : http.RequestMethod.POST),
      header: headers, usingCache: false, maxRedirects: 0,
      expectDataType: http.HttpDataType.STRING, connectTimeout: 10000, readTimeout: 20000
    }
    if (body) options.extraData = body
    try {
      const response = await request.request(url, options)
      if (response.responseCode < 200 || response.responseCode >= 300) {
        throw new Error('请求失败 ' + response.responseCode)
      }
      return response.result as string
    } finally {
      request.destroy()
    }
  }
}
