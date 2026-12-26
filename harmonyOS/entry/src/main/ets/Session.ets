import { BusinessError } from '@kit.BasicServicesKit'
import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'

function lookup(): asset.AssetMap {
  const query: asset.AssetMap = new Map()
  query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('matrix-session-v1'))
  return query
}

export async function readSession(): Promise<string> {
  if (!canIUse('SystemCapability.Security.Asset')) return ''
  const query = lookup()
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  try {
    const rows = await asset.query(query)
    if (!rows.length) return ''
    const bytes = rows[0].get(asset.Tag.SECRET) as Uint8Array
    return util.TextDecoder.create('utf-8').decodeToString(bytes)
  } catch (error) {
    if ((error as BusinessError).code === 24000002) return ''
    throw new Error('无法读取手表会话')
  }
}

export async function saveSession(value: string): Promise<void> {
  if (!canIUse('SystemCapability.Security.Asset')) throw new Error('无法保存会话')
  const record = lookup()
  record.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED)
  record.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(value))
  await asset.add(record)
}

export async function clearSession(): Promise<void> {
  if (!canIUse('SystemCapability.Security.Asset')) return
  try {
    await asset.remove(lookup())
  } catch (error) {
    if ((error as BusinessError).code !== 24000002) throw new Error('无法清除手表会话')
  }
}
