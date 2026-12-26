import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

export function coverage({ period, source, total, rows }) {
  const valid = s => typeof s === 'string' && s.trim().length > 0
  if (!valid(period) || !valid(source) || !Number.isSafeInteger(total) || total <= 0 || !Array.isArray(rows)) {
    throw Error('缺少统计期、销量来源、总销量或明细')
  }
  let verified = 0, blocked = 0, listed = 0
  const seen = new Set()
  for (const row of rows) {
    const fields = [row.model, row.firmware, row.phone]
    const id = JSON.stringify(fields)
    if (!fields.every(valid) || seen.has(id) || !Number.isSafeInteger(row.units) || row.units < 0 ||
        (row.blocked !== undefined && typeof row.blocked !== 'boolean') ||
        (row.evidence !== undefined && (!valid(row.evidence) || row.blocked))) throw Error('分组或验收数据有误')
    seen.add(id)
    listed += row.units
    if (listed > total) throw Error('明细超过总销量')
    if (row.blocked) blocked += row.units
    if (row.evidence) verified += row.units
  }
  return { period, source, total, verified, blocked, unknown: total - verified - blocked,
    verifiedShare: verified / total, upperBound: (total - blocked) / total,
    minimumMet: verified / total >= 0.5, targetMet: verified / total >= 0.6 }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(coverage(JSON.parse(readFileSync(process.argv[2], 'utf8'))), null, 2))
}
