import assert from "node:assert/strict"
import test from "node:test"
import { deviceCsv, type ExportDevice } from "../src/lib/devices/export"

function device(id: string, name: string, serial_number = "serial"): ExportDevice {
  return { id, name, serial_number, status: "registered", created_at: "2026-01-01" }
}

test("exports every page, including short pages, with CSV and formula escaping", async () => {
  const cursors: (string | undefined)[] = []
  const pages = [[device("2", 'Line "two",\nnext', "\t=1")], []]
  const output: string[] = []
  for await (const chunk of deviceCsv([device("1", "  =1+1")], async (cursor) => {
    cursors.push(cursor)
    return pages.shift() ?? []
  })) output.push(chunk)
  assert.deepEqual(cursors, ["1", "2"])
  assert.equal(output.join(""),
    'id,name,serial_number,status,created_at\r\n' +
    '"1","\'  =1+1","serial","registered","2026-01-01"\r\n' +
    '"2","Line ""two"",\nnext","\'\t=1","registered","2026-01-01"\r\n')
})

test("propagates page errors instead of completing a partial export", async () => {
  const iterator = deviceCsv([device("1", "one")], async () => { throw new Error("database failure") })
  await iterator.next()
  await iterator.next()
  await assert.rejects(iterator.next(), /database failure/)
})

test("protects additional spreadsheet formula prefixes and handles empty exports", async () => {
  const values = ["+1", "-1", "@cmd", " \tvalue", "\uFEFF\uFF1D1"]
  const rows = values.map((value, index) => device(String(index), value))
  const output: string[] = []
  for await (const chunk of deviceCsv(rows, async () => [])) output.push(chunk)
  for (const value of values) assert.ok(output.join("").includes(`"'${value}"`))

  const empty: string[] = []
  for await (const chunk of deviceCsv([], async () => { throw new Error("unexpected query") })) empty.push(chunk)
  assert.deepEqual(empty, ["id,name,serial_number,status,created_at\r\n"])
})
