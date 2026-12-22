function download(name, contents, type) {
  const url = URL.createObjectURL(new Blob([contents], {type}));
  const link = document.createElement('a');
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export async function exportFinance(format, name, headers, rows) {
  const data = [headers, ...rows];
  if (format === 'csv') {
    const cell = value => {
      const raw = String(value ?? '');
      const safe = typeof value === 'string' && /^[\s]*[=+\-@\t\r]/.test(raw) ? "'" + raw : raw;
      return '"' + safe.replaceAll('"', '""') + '"';
    };
    download(name + '.csv', '\uFEFF' + data.map(row => row.map(cell).join(',')).join('\r\n'), 'text/csv;charset=utf-8');
    return;
  }

  const {zipSync, strToU8} = await import('fflate');
  const xml = value => String(value ?? '').replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g,'')
    .replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
  const rowsXml = data.map((row, index) => {
    const cells = row.map(value => typeof value === 'number' && Number.isFinite(value)
      ? '<c><v>' + value + '</v></c>'
      : '<c t="inlineStr"><is><t xml:space="preserve">' + xml(value) + '</t></is></c>').join('');
    return '<row r="' + (index + 1) + '">' + cells + '</row>';
  }).join('');
  const relationship = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/';
  const spreadsheet = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const packageRelationships = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const files = {
    '[Content_Types].xml':'<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
    '_rels/.rels':'<Relationships xmlns="' + packageRelationships + '"><Relationship Id="rId1" Type="' + relationship + 'officeDocument" Target="xl/workbook.xml"/></Relationships>',
    'xl/workbook.xml':'<workbook xmlns="' + spreadsheet + '" xmlns:r="' + relationship.slice(0,-1) + '"><sheets><sheet name="รายงานการเงิน" sheetId="1" r:id="rId1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels':'<Relationships xmlns="' + packageRelationships + '"><Relationship Id="rId1" Type="' + relationship + 'worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
    'xl/worksheets/sheet1.xml':'<worksheet xmlns="' + spreadsheet + '"><sheetData>' + rowsXml + '</sheetData></worksheet>'
  };
  download(name + '.xlsx', zipSync(Object.fromEntries(Object.entries(files).map(([path,text]) => [path,strToU8(text)]))), 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
}
