import test from 'node:test'
import assert from 'node:assert/strict'
import { coverage } from './coverage.mjs'

test('use total sales, including unknowns, and exclude blocked pairings', () => {
  const data = { period: 'fixture', source: 'fixture', total: 100, rows: [
    { model: 'A', firmware: '1', phone: 'a', units: 50, evidence: 'test only' },
    { model: 'A', firmware: '1', phone: 'b', units: 21, blocked: true },
    { model: 'B', firmware: '2', phone: 'a', units: 10 }
  ] }
  const result = coverage(data)
  assert.equal(result.verifiedShare, 0.5)
  assert.equal(result.upperBound, 0.79)
  assert.equal(result.unknown, 29)
  assert.equal(result.minimumMet, true)
  assert.equal(result.targetMet, false)
  data.rows[2].evidence = 'test only'
  assert.equal(coverage(data).targetMet, true)
  assert.throws(() => coverage({ ...data, total: 80 }))
  assert.throws(() => coverage({ ...data, rows: [data.rows[2], data.rows[2]] }))
})
