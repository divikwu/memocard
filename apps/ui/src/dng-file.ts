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

// DNG often places DefaultCropSize in a RAW SubIFD, with the JPEG preview in IFD0.
// Only inspect the explicitly referenced directories. No traversal of arbitrary tag chains.
export async function dngCrop(file: Blob, subIFD: unknown): Promise<number[] | undefined> {
  const offsets = typeof subIFD === 'number' ? [subIFD] : subIFD;
  if (!(Array.isArray(offsets) || offsets instanceof Uint32Array) || offsets.length > 16) return;
  const little = new DataView(await file.slice(0, 2).arrayBuffer()).getUint16(0) === 0x4949;
  for (const address of offsets) {
    if (!Number.isInteger(address) || address < 8 || address + 2 > file.size) continue;
    const count = new DataView(await file.slice(address, address + 2).arrayBuffer()).getUint16(0, little);
    const start = address + 2, end = start + count * 12;
    if (count > 4096 || end > file.size) continue;
    const directory = new DataView(await file.slice(start, end).arrayBuffer());
    let crop, main = true;
    for (let index = 0; index < directory.byteLength; index += 12) {
      const tag = directory.getUint16(index, little);
      if (tag === 254) main = directory.getUint32(index + 8, little) === 0;
      if (tag !== 50720 || directory.getUint32(index + 4, little) !== 2) continue;
      const type = directory.getUint16(index + 2, little);
      if (type === 3) crop = [directory.getUint16(index + 8, little), directory.getUint16(index + 10, little)];
      if (type === 4 || type === 5) {
        const offset = directory.getUint32(index + 8, little), bytes = type === 4 ? 8 : 16;
        if (offset + bytes > file.size) continue;
        const data = new DataView(await file.slice(offset, offset + bytes).arrayBuffer());
        const value = (i: number) => data.getUint32(i, little);
        crop = type === 4 ? [value(0), value(4)] : [value(0) / value(4), value(8) / value(12)];
      }
    }
    if (main && crop) return crop;
  }
}
