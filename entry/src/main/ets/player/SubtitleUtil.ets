import { SubtitleSource } from '../model/MediaModels';

/** 外挂字幕扩展名（小写，带点） */
export const SUBTITLE_EXTS: string[] = ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.idx'];

const LANG_MAP: Record<string, string> = {
  'zh': 'zh',
  'chs': 'zh',
  'chi': 'zh',
  'zho': 'zh',
  'cn': 'zh',
  'zh-cn': 'zh',
  'zh-hans': 'zh',
  'zh-sg': 'zh',
  'cht': 'zh',
  'zh-tw': 'zh',
  'zh-hant': 'zh',
  'zh-hk': 'zh',
  'en': 'en',
  'eng': 'en',
  'ja': 'ja',
  'jpn': 'ja',
  'jp': 'ja',
  'ko': 'ko',
  'kor': 'ko',
  'kr': 'ko',
  'fr': 'fr',
  'fre': 'fr',
  'fra': 'fr',
  'de': 'de',
  'ger': 'de',
  'deu': 'de',
  'es': 'es',
  'spa': 'es',
  'ru': 'ru',
  'rus': 'ru',
  'pt': 'pt',
  'por': 'pt',
  'it': 'it',
  'ita': 'it'
};

const FLAG_TOKENS: string[] = ['forced', 'default', 'sd', 'hd', 'cc', 'full', 'foreign'];

/** 从文件名/URL 路径识别字幕扩展名（返回带点小写扩展名，非字幕返回空串） */
export function subtitleExtOf(name: string): string {
  let lower = name.toLowerCase().trim();
  const q = lower.indexOf('?');
  if (q >= 0) {
    lower = lower.substring(0, q);
  }
  const hash = lower.indexOf('#');
  if (hash >= 0) {
    lower = lower.substring(0, hash);
  }
  for (const ext of SUBTITLE_EXTS) {
    if (lower.endsWith(ext)) {
      return ext;
    }
  }
  return '';
}

/** 去掉字幕扩展名后的文件名 */
export function subtitleStemOf(name: string): string {
  const ext = subtitleExtOf(name);
  if (ext.length > 0) {
    return name.substring(0, name.length - ext.length);
  }
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

export function subtitleMimeForExt(extWithDot: string): string {
  const ext = extWithDot.toLowerCase();
  if (ext === '.srt' || ext === 'srt') {
    return 'application/x-subrip';
  }
  if (ext === '.vtt' || ext === 'vtt') {
    return 'text/vtt';
  }
  if (ext === '.ass' || ext === 'ass' || ext === '.ssa' || ext === 'ssa') {
    return 'text/x-ssa';
  }
  if (ext === '.sub' || ext === 'sub' || ext === '.idx' || ext === 'idx') {
    return 'text/plain';
  }
  return 'application/octet-stream';
}

/** Jellyfin / 容器字幕编码名 -> 文件扩展名（不带点） */
export function subtitleExtForCodec(codec: string): string {
  const c = codec.toLowerCase();
  if (c === 'subrip' || c === 'srt' || c === 's_text/srt' || c === 'text') {
    return 'srt';
  }
  if (c === 'ass') {
    return 'ass';
  }
  if (c === 'ssa') {
    return 'ssa';
  }
  if (c === 'webvtt' || c === 'vtt') {
    return 'vtt';
  }
  if (c === 'vobsub' || c === 'dvdsub') {
    return 'sub';
  }
  if (c === 'pgssub' || c === 'hdmv_pgs_subtitle' || c === 'pgs') {
    return 'sup';
  }
  return 'srt';
}

export function subtitleMimeForCodec(codec: string): string {
  return subtitleMimeForExt(subtitleExtForCodec(codec));
}

/** 推断字幕源缓存文件扩展名（不带点）：优先 URL 后缀，其次 mime */
export function subtitleExtForSource(src: SubtitleSource): string {
  const fromUrl = subtitleExtOf(src.url);
  if (fromUrl.length > 0) {
    return fromUrl.substring(1);
  }
  const mime = src.mime.toLowerCase();
  if (mime.indexOf('subrip') >= 0) {
    return 'srt';
  }
  if (mime.indexOf('vtt') >= 0) {
    return 'vtt';
  }
  if (mime.indexOf('ssa') >= 0 || mime.indexOf('ass') >= 0) {
    return 'ass';
  }
  return 'srt';
}

/** 从字幕文件名尾部的语言标记猜测语言代码（zh/en/ja 等），无法判断返回空串 */
export function guessSubtitleLanguage(name: string): string {
  const stem = subtitleStemOf(name).toLowerCase();
  const tokens = stem.split(/[._\-\s\[\]()]+/);
  for (let i = tokens.length - 1; i >= 0; i--) {
    const t = tokens[i];
    if (t.length === 0) {
      continue;
    }
    const mapped = LANG_MAP[t];
    if (mapped !== undefined) {
      return mapped;
    }
    if (FLAG_TOKENS.indexOf(t) >= 0) {
      continue;
    }
    // 只向后检查尾部连续的标记/语言 token，避免误匹配片名中的字母
    break;
  }
  return '';
}

function hex8(n: number): string {
  let s = Math.floor(Math.abs(n)).toString(16);
  while (s.length < 8) {
    s = `0${s}`;
  }
  return s.substring(s.length - 8);
}

/** 解析后的字幕条目（时间轴 + 纯文本） */
export interface SubtitleCue {
  startMs: number;
  endMs: number;
  text: string;
}

function parseClockToken(raw: string): number {
  const s = raw.trim().replace(',', '.');
  const parts = s.split(':');
  if (parts.length === 0) {
    return -1;
  }
  let h = 0;
  let m = 0;
  let secPart = '';
  if (parts.length >= 3) {
    h = Number(parts[0]);
    m = Number(parts[1]);
    secPart = parts[2];
  } else if (parts.length === 2) {
    m = Number(parts[0]);
    secPart = parts[1];
  } else {
    secPart = parts[0];
  }
  const sec = Number(secPart);
  if (isNaN(h) || isNaN(m) || isNaN(sec)) {
    return -1;
  }
  return Math.floor((h * 3600 + m * 60) * 1000 + sec * 1000);
}

function stripSubtitleMarkup(text: string, isAss: boolean): string {
  let out = text;
  if (isAss) {
    out = out.replace(/\{[^}]*\}/g, '');
    out = out.replace(/\\N/g, '\n');
    out = out.replace(/\\n/g, '\n');
    out = out.replace(/\\h/g, ' ');
  } else {
    out = out.replace(/<[^>]*>/g, '');
    out = out.replace(/&nbsp;/g, ' ');
    out = out.replace(/&amp;/g, '&');
    out = out.replace(/&lt;/g, '<');
    out = out.replace(/&gt;/g, '>');
  }
  return out.trim();
}

function parseAssCues(content: string): SubtitleCue[] {
  const cues: SubtitleCue[] = [];
  const lines = content.split('\n');
  let inEvents = false;
  let startIdx = 1;
  let endIdx = 2;
  let textIdx = 9;
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (line.length === 0) {
      continue;
    }
    if (line.startsWith('[')) {
      inEvents = line.toLowerCase() === '[events]';
      continue;
    }
    if (!inEvents) {
      continue;
    }
    if (line.toLowerCase().startsWith('format:')) {
      const fields = line.substring(7).split(',');
      for (let i = 0; i < fields.length; i++) {
        const f = fields[i].trim().toLowerCase();
        if (f === 'start') {
          startIdx = i;
        } else if (f === 'end') {
          endIdx = i;
        } else if (f === 'text') {
          textIdx = i;
        }
      }
      continue;
    }
    if (!line.toLowerCase().startsWith('dialogue:')) {
      continue;
    }
    const payload = line.substring(9).trim();
    const parts = payload.split(',');
    if (parts.length <= textIdx || parts.length <= startIdx || parts.length <= endIdx) {
      continue;
    }
    const startMs = parseClockToken(parts[startIdx]);
    const endMs = parseClockToken(parts[endIdx]);
    if (startMs < 0 || endMs <= startMs) {
      continue;
    }
    const textParts: string[] = [];
    for (let i = textIdx; i < parts.length; i++) {
      textParts.push(parts[i]);
    }
    const text = stripSubtitleMarkup(textParts.join(','), true);
    if (text.length > 0) {
      cues.push({ startMs: startMs, endMs: endMs, text: text });
    }
  }
  return cues;
}

function parseTimedTextCues(content: string): SubtitleCue[] {
  const cues: SubtitleCue[] = [];
  const lines = content.split('\n');
  let i = 0;
  while (i < lines.length) {
    const line = lines[i].trim();
    const arrow = line.indexOf('-->');
    if (arrow < 0) {
      i++;
      continue;
    }
    const left = line.substring(0, arrow).trim();
    const rightRaw = line.substring(arrow + 3).trim();
    const rightTokens = rightRaw.split(/\s+/);
    const right = rightTokens.length > 0 ? rightTokens[0] : '';
    const startMs = parseClockToken(left);
    const endMs = parseClockToken(right);
    i++;
    const textLines: string[] = [];
    while (i < lines.length && lines[i].trim().length > 0) {
      const t = stripSubtitleMarkup(lines[i], false);
      if (t.length > 0) {
        textLines.push(t);
      }
      i++;
    }
    if (startMs >= 0 && endMs > startMs && textLines.length > 0) {
      cues.push({ startMs: startMs, endMs: endMs, text: textLines.join('\n') });
    }
  }
  return cues;
}

/** 解析 SRT / WebVTT / ASS / SSA 文本为时间轴字幕条目（按开始时间排序） */
export function parseSubtitleCues(content: string, ext: string): SubtitleCue[] {
  let text = content;
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) {
    text = text.substring(1);
  }
  text = text.replace(/\r\n/g, '\n');
  text = text.replace(/\r/g, '\n');
  if (text.trim().length === 0) {
    return [];
  }
  const lowerExt = ext.toLowerCase();
  const isAss = lowerExt.indexOf('ass') >= 0 || lowerExt.indexOf('ssa') >= 0 ||
    text.indexOf('[Events]') >= 0 || text.indexOf('Dialogue:') >= 0;
  let cues: SubtitleCue[] = [];
  if (isAss) {
    cues = parseAssCues(text);
  } else {
    cues = parseTimedTextCues(text);
  }
  cues.sort((a: SubtitleCue, b: SubtitleCue) => a.startMs - b.startMs);
  return cues;
}

/** 查询指定时间点应显示的字幕文本（无匹配返回空串） */
export function findActiveCueText(cues: SubtitleCue[], timeMs: number): string {
  if (cues.length === 0) {
    return '';
  }
  let lo = 0;
  let hi = cues.length - 1;
  let ans = -1;
  while (lo <= hi) {
    const mid = Math.floor((lo + hi) / 2);
    if (cues[mid].startMs <= timeMs) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  for (let i = ans; i >= 0 && i >= ans - 4; i--) {
    const c = cues[i];
    if (timeMs >= c.startMs && timeMs <= c.endMs) {
      return c.text;
    }
  }
  return '';
}

/** 字幕缓存文件名（sourceId + URL 的稳定哈希，不含凭据之外的敏感信息） */
export function subtitleCacheKey(sourceId: string, url: string): string {
  const input = `${sourceId}|${url}`;
  let h1 = 5381;
  let h2 = 2166136261 % 4294967296;
  for (let i = 0; i < input.length; i++) {
    const c = input.charCodeAt(i);
    h1 = (h1 * 33 + c) % 4294967296;
    h2 = (h2 * 31 + c) % 4294967296;
  }
  return `${hex8(h1)}${hex8(h2)}`;
}
