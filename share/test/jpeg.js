// Builds small files that have the form of a JPEG, to try what may be in one. There is no picture in them.
const bytes = (text) => Buffer.from(text, "latin1");
export const segment = (marker, body) => {
  const length = Buffer.alloc(2);
  length.writeUInt16BE(body.length + 2);
  return Buffer.concat([Buffer.from([0xff, marker]), length, body]);
};
const pair = (number) => [number >> 8, number & 0xff];

export const JFIF = segment(0xe0, Buffer.concat([bytes("JFIF\0"), Buffer.from([1, 1, 0, 0, 1, 0, 1, 0, 0])]));
export const table = (id) => segment(0xdb, Buffer.concat([Buffer.from([id]), Buffer.alloc(64, 1)]));
export const codes = segment(0xc4, Buffer.concat([Buffer.from([0, 1]), Buffer.alloc(15), Buffer.from([0])]));
export const frame = (width, height, marker = 0xc0) =>
  segment(marker, Buffer.from([8, ...pair(height), ...pair(width), 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1]));
export const scan = Buffer.concat([
  segment(0xda, Buffer.from([3, 1, 0, 2, 0, 3, 0, 0, 63, 0])),
  // With a byte that looks like a marker, and a mark to start anew.
  Buffer.from([0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56]),
]);
export const END = Buffer.from([0xff, 0xd9]);

export function jpeg({ width = 1024, height = 768, before = [JFIF], between = [], picture = [scan], after = [], marker } = {}) {
  const parts = [Buffer.from([0xff, 0xd8]), ...before, table(0), table(1), ...between, frame(width, height, marker), codes, ...picture];
  return new Uint8Array(Buffer.concat([...parts, END, ...after]));
}

export const HIDDEN = {
  exif: segment(0xe1, bytes("Exif\0\0MM\0*GPSLatitude 44.6")),
  xmp: segment(0xe1, bytes("http://ns.adobe.com/xap/1.0/\0<x:xmpmeta/>")),
  iptc: segment(0xed, bytes("Photoshop 3.0\x008BIM\x04\x04")),
  comment: segment(0xfe, bytes("taken at home")),
  profile: segment(0xe2, bytes("ICC_PROFILE\0\x01\x01")),
  "second picture": segment(0xe2, bytes("MPF\0MM\0*")),
  extra: segment(0xeb, bytes("anything")),
};
