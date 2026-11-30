// DNGVersion (50706) is required in the first TIFF directory. Read only that
// directory, even when the sensor data is hundreds of megabytes.
export async function isDngFile(file: Blob): Promise<boolean> {
  const header = new DataView(await file.slice(0, 8).arrayBuffer());
  if (header.byteLength < 8) return false;
  const order = header.getUint16(0);
  const little = order === 0x4949;
  if ((!little && order !== 0x4d4d) || header.getUint16(2, little) !== 42) return false;
  const offset = header.getUint32(4, little);
  if (offset < 8 || offset + 2 > file.size) return false;
  const count = new DataView(await file.slice(offset, offset + 2).arrayBuffer()).getUint16(0, little);
  const start = offset + 2, end = start + count * 12;
  if (end + 4 > file.size) return false;
  const entries = new DataView(await file.slice(start, end).arrayBuffer());
  for (let i = 0; i < entries.byteLength; i += 12) {
    if (entries.getUint16(i, little) === 50706 && entries.getUint16(i + 2, little) === 1 &&
        entries.getUint32(i + 4, little) === 4 && entries.getUint8(i + 8) === 1) return true;
  }
  return false;
}
