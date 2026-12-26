// Tiny made-up files for upload tests: only what a type check looks at (a real zip with the wanted names inside, an old Office header with its part names).
const zip = names => {
  const L = [], C = []; let at = 0;
  for (const n of names) {
    const b = Buffer.from(n), l = Buffer.alloc(30), c = Buffer.alloc(46);
    l.writeUInt32LE(0x04034b50, 0); l.writeUInt16LE(b.length, 26); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(b.length, 28); c.writeUInt32LE(at, 42);
    L.push(l, b); C.push(c, b); at += 30 + b.length;
  }
  const cd = Buffer.concat(C), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(names.length, 8); e.writeUInt16LE(names.length, 10); e.writeUInt32LE(cd.length, 12); e.writeUInt32LE(at, 16);
  return Buffer.concat([...L, cd, e]);
};
const old = parts => Buffer.concat([Buffer.from([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]), Buffer.alloc(504), ...parts.map(p => Buffer.concat([Buffer.from(p, 'utf16le'), Buffer.alloc(64)]))]);
const CT = '[Content_Types].xml';
module.exports = { zip, old, xlsx: zip([CT, 'xl/workbook.xml', 'xl/worksheets/sheet1.xml']), docx: zip([CT, 'word/document.xml']), xlsm: zip([CT, 'xl/workbook.xml', 'xl/vbaProject.bin']), xls: old(['Root Entry', 'Workbook']), doc: old(['Root Entry', 'WordDocument']),
  xlsMacro: old(['Workbook', '_VBA_PROJECT']), pdf: Buffer.from('%PDF-1.7\n%test\n'), png: Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0]), jpg: Buffer.from([255, 216, 255, 224, 0]), csv: Buffer.from('\ufeffالخدمة,السعر\nتجربة,100\n') };
