/**
 * WebDAV 媒体库通用工具：路径规范化/虚拟路径 token 编解码、扩展名判断、
 * NAS 噪音目录过滤、自然排序、稳定 ID 哈希与并发信号量。
 */

const VIDEO_EXTS: string[] = [
  '.mp4', '.m4v', '.mkv', '.webm', '.mov', '.avi', '.wmv', '.flv',
  '.mpeg', '.mpg', '.ts', '.m2ts', '.3gp', '.ogv', '.rmvb', '.vob', '.asf', '.f4v'
];
const IMAGE_EXTS: string[] = ['.jpg', '.jpeg', '.png', '.webp', '.tbn', '.bmp'];
const SUBTITLE_EXTS: string[] = ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.sup'];
const NOISE_NAMES: string[] = [
  '@eadir', '.@__thumb', '#recycle', '$recycle.bin', 'system volume information',
  '.ds_store', 'thumbs.db', '.trash', '.trashes'
];

export function extOf(name: string): string {
  const lower = name.toLowerCase();
  const dot = lower.lastIndexOf('.');
  if (dot <= 0) {
    return '';
  }
  return lower.substring(dot);
}

export function stemOf(name: string): string {
  const dot = name.lastIndexOf('.');
  if (dot <= 0) {
    return name;
  }
  return name.substring(0, dot);
}

export function isVideoExt(ext: string): boolean {
  return VIDEO_EXTS.indexOf(ext.toLowerCase()) >= 0;
}

export function isVideoName(name: string): boolean {
  return isVideoExt(extOf(name));
}

export function isImageName(name: string): boolean {
  return IMAGE_EXTS.indexOf(extOf(name)) >= 0;
}

export function isSubtitleName(name: string): boolean {
  return SUBTITLE_EXTS.indexOf(extOf(name)) >= 0;
}

export function isNfoName(name: string): boolean {
  return extOf(name) === '.nfo';
}

export function isNoiseName(name: string): boolean {
  const trimmed = name.trim();
  if (trimmed.length === 0) {
    return true;
  }
  const lower = trimmed.toLowerCase();
  if (NOISE_NAMES.indexOf(lower) >= 0) {
    return true;
  }
  return lower.startsWith('.');
}

/** 规范化服务端相对路径：使用 '/' 分隔、去掉首尾 '/'，根目录返回空串 */
export function normalizeRelPath(raw: string): string {
  const replaced = raw.trim().replace(/\\/g, '/');
  const parts = replaced.split('/');
  const out: string[] = [];
  for (const p of parts) {
    if (p.length > 0) {
      out.push(p);
    }
  }
  return out.join('/');
}

/** 把相对路径编码为可放进虚拟 path 的 token（安全字符，不含 ':'） */
export function encodeRelPath(relPath: string): string {
  return encodeURIComponent('/' + normalizeRelPath(relPath));
}

/** 解码虚拟 path token 为规范化相对路径（根目录为空串） */
export function decodeRelPath(token: string): string {
  let decoded = token;
  try {
    decoded = decodeURIComponent(token);
  } catch (e) {
    decoded = token;
  }
  return normalizeRelPath(decoded);
}

export function safeDecodeUri(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch (e) {
    return raw;
  }
}

export function pad2(n: number): string {
  if (n < 10) {
    return `0${n}`;
  }
  return `${n}`;
}

function hex8(n: number): string {
  let s = Math.floor(Math.abs(n)).toString(16);
  while (s.length < 8) {
    s = `0${s}`;
  }
  return s.substring(s.length - 8);
}

/** 稳定内容哈希（用于本地索引 ID，不含任何凭据） */
export function hashText(input: string): string {
  let h1 = 5381;
  let h2 = 2166136261 % 4294967296;
  for (let i = 0; i < input.length; i++) {
    const c = input.charCodeAt(i);
    h1 = (h1 * 33 + c) % 4294967296;
    h2 = (h2 * 31 + c) % 4294967296;
  }
  return `${hex8(h1)}${hex8(h2)}`;
}

export function stableWebDavId(kind: string, relativePath: string): string {
  return `webdav:${kind}:${hashText(normalizeRelPath(relativePath))}`;
}

export function libraryIdForPath(relPath: string): string {
  return `webdav:lib:${hashText(normalizeRelPath(relPath))}`;
}

const CHUNK_RE = /(\d+|\D+)/g;

function splitChunks(s: string): string[] {
  const m = s.toLowerCase().match(CHUNK_RE);
  return m ? m : [];
}

export function naturalCompare(a: string, b: string): number {
  const ac = splitChunks(a);
  const bc = splitChunks(b);
  const minLen = ac.length < bc.length ? ac.length : bc.length;
  for (let i = 0; i < minLen; i++) {
    const x = ac[i];
    const y = bc[i];
    if (x === y) {
      continue;
    }
    const an = parseInt(x, 10);
    const bn = parseInt(y, 10);
    if (!isNaN(an) && !isNaN(bn)) {
      const diffNum = an - bn;
      if (diffNum !== 0) {
        return diffNum;
      }
    }
    if (x < y) {
      return -1;
    }
    if (x > y) {
      return 1;
    }
  }
  return ac.length - bc.length;
}

/** 解码 XML 文本实体（命名实体与十进制/十六进制数字实体） */
export function decodeXmlEntities(input: string): string {
  let out = '';
  let i = 0;
  while (i < input.length) {
    const amp = input.indexOf('&', i);
    if (amp < 0) {
      out += input.substring(i);
      break;
    }
    out += input.substring(i, amp);
    const semi = input.indexOf(';', amp + 1);
    if (semi < 0 || semi - amp > 12) {
      out += '&';
      i = amp + 1;
      continue;
    }
    const ent = input.substring(amp + 1, semi);
    let decoded = '';
    if (ent === 'amp') {
      decoded = '&';
    } else if (ent === 'lt') {
      decoded = '<';
    } else if (ent === 'gt') {
      decoded = '>';
    } else if (ent === 'quot') {
      decoded = '"';
    } else if (ent === 'apos') {
      decoded = '\'';
    } else if (ent.startsWith('#x') || ent.startsWith('#X')) {
      const code = parseInt(ent.substring(2), 16);
      if (!isNaN(code) && code >= 0 && code <= 0x10ffff) {
        decoded = codePointToString(code);
      }
    } else if (ent.startsWith('#')) {
      const code = parseInt(ent.substring(1), 10);
      if (!isNaN(code) && code >= 0 && code <= 0x10ffff) {
        decoded = codePointToString(code);
      }
    }
    if (decoded.length > 0) {
      out += decoded;
      i = semi + 1;
    } else {
      out += input.substring(amp, semi + 1);
      i = semi + 1;
    }
  }
  return out;
}

function codePointToString(code: number): string {
  if (code <= 0xffff) {
    return String.fromCharCode(code);
  }
  const v = code - 0x10000;
  const high = 0xd800 + (v >> 10);
  const low = 0xdc00 + (v & 0x3ff);
  return String.fromCharCode(high) + String.fromCharCode(low);
}

/** 解析 HTTP（RFC1123）或 ISO 时间字符串为毫秒时间戳，失败返回 0 */
export function parseHttpDate(raw: string): number {
  const text = raw.trim();
  if (text.length === 0) {
    return 0;
  }
  const direct = Date.parse(text);
  if (!isNaN(direct)) {
    return direct;
  }
  const m = text.match(/^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})/);
  if (!m) {
    return 0;
  }
  const months: string[] = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  const day = parseInt(m[1], 10);
  const month = months.indexOf(m[2].toLowerCase()) + 1;
  const year = parseInt(m[3], 10);
  const hour = parseInt(m[4], 10);
  const minute = parseInt(m[5], 10);
  const second = parseInt(m[6], 10);
  if (isNaN(day) || month <= 0 || isNaN(year)) {
    return 0;
  }
  return Date.UTC(year, month - 1, day, hour, minute, second);
}

/** 并发限制信号量 */
export class Semaphore {
  private max: number;
  private active: number = 0;
  private waiters: Array<() => void> = [];

  constructor(max: number) {
    this.max = max > 0 ? max : 1;
  }

  async acquire(): Promise<void> {
    if (this.active < this.max) {
      this.active++;
      return;
    }
    await new Promise<void>((resolve: () => void) => {
      this.waiters.push(resolve);
    });
  }

  release(): void {
    if (this.waiters.length > 0) {
      const next = this.waiters.shift();
      if (next !== undefined) {
        next();
      }
      return;
    }
    this.active--;
    if (this.active < 0) {
      this.active = 0;
    }
  }
}
