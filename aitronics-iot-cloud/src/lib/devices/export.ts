export type ExportDevice = {
  id: string
  name: string
  serial_number: string
  status: string
  created_at: string
}

export type FetchDevicePage = (afterId?: string) => Promise<ExportDevice[]>

function csvCell(value: string): string {
  const safe = /^[\s\uFEFF]*[\t\r\n=+\-@\uFF1D\uFF0B\uFF0D\uFF20]/u.test(value) ? `'${value}` : value
  return `"${safe.replace(/"/g, '""')}"`
}

export async function* deviceCsv(firstPage: ExportDevice[], fetchPage: FetchDevicePage) {
  yield "id,name,serial_number,status,created_at\r\n"
  let page = firstPage
  while (page.length > 0) {
    yield page.map((device) =>
      [device.id, device.name, device.serial_number, device.status, device.created_at].map(csvCell).join(",")
    ).join("\r\n") + "\r\n"
    page = await fetchPage(page[page.length - 1].id)
  }
}
