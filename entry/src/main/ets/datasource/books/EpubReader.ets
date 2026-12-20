import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';

export interface BookPage {
  /** 该页所属章节标题 */
  chapterTitle: string;
  /** 该页正文 */
  text: string;
}

export interface BookChapter {
  title: string;
  text: string;
}

export interface ParsedBook {
  title: string;
  pages: BookPage[];
  chapters: BookChapter[];
  chapterCount: number;
}

interface ManifestItem {
  id: string;
  href: string;
  mediaType: string;
}

const MAX_SPINE_DOCS = 80;
const PAGE_CHAR_TARGET = 720;

function ensureExtractDir(dir: string): void {
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    try {
      fs.mkdirSync(dir, true);
    } catch (e2) {
      throw new Error('无法创建解压目录');
    }
  }
}

function readHead(path: string, count: number): Uint8Array {
  try {
    if (!fs.accessSync(path)) {
      throw new Error('missing');
    }
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const buf = new ArrayBuffer(count);
      const n = fs.readSync(file.fd, buf);
      if (n <= 0) {
        return new Uint8Array(0);
      }
      return new Uint8Array(buf, 0, n);
    } finally {
      fs.closeSync(file);
    }
  } catch (e) {
    throw new Error('无法读取书籍缓存文件');
  }
}

function asciiOf(bytes: Uint8Array, start: number, end: number): string {
  let out = '';
  for (let i = start; i < end && i < bytes.length; i++) {
    out += String.fromCharCode(bytes[i]);
  }
  return out;
}

function stripBom(s: string): string {
  if (s.length > 0 && s.charCodeAt(0) === 0xFEFF) {
    return s.substring(1);
  }
  return s;
}

function firstGroup(text: string, re: RegExp): string {
  const m = re.exec(text);
  if (m !== null && m.length > 1) {
    return m[1];
  }
  return '';
}

function attrValue(tag: string, name: string): string {
  const reDouble = new RegExp('(?:^|\\s)' + name + '\\s*=\\s*"([^"]*)"', 'i');
  const md = reDouble.exec(tag);
  if (md !== null && md.length > 1) {
    return md[1];
  }
  const reSingle = new RegExp('(?:^|\\s)' + name + "\\s*=\\s*'([^']*)'", 'i');
  const ms = reSingle.exec(tag);
  if (ms !== null && ms.length > 1) {
    return ms[1];
  }
  return '';
}

export function decodeEntities(input: string): string {
  let out = input.replace(/&#x([0-9a-fA-F]+);/g, (match: string, hex: string): string => {
    const cp = parseInt(hex, 16);
    if (isNaN(cp) || cp <= 0 || cp > 0x10FFFF) {
      return match;
    }
    return String.fromCodePoint(cp);
  });
  out = out.replace(/&#([0-9]+);/g, (match: string, dec: string): string => {
    const cp = parseInt(dec, 10);
    if (isNaN(cp) || cp <= 0 || cp > 0x10FFFF) {
      return match;
    }
    return String.fromCodePoint(cp);
  });
  out = out.replace(/&nbsp;/gi, ' ')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&apos;/gi, "'")
    .replace(/&mdash;/gi, '—')
    .replace(/&ndash;/gi, '–')
    .replace(/&hellip;/gi, '…')
    .replace(/&ldquo;/gi, '“')
    .replace(/&rdquo;/gi, '”')
    .replace(/&lsquo;/gi, '‘')
    .replace(/&rsquo;/gi, '’')
    .replace(/&amp;/gi, '&');
  return out;
}

function safeDecodeUri(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (e) {
    return s;
  }
}

function cleanInline(s: string): string {
  let t = s.replace(/<[^>]+>/g, ' ');
  t = decodeEntities(t);
  t = t.replace(/[\r\n\t]+/g, ' ');
  t = t.replace(/\s+/g, ' ').trim();
  return t;
}

function extractTitle(html: string, fallback: string): string {
  let t = firstGroup(html, /<h[1-3]\b[^>]*>([\s\S]*?)<\/h[1-3]>/i);
  if (t.length === 0) {
    t = firstGroup(html, /<title\b[^>]*>([\s\S]*?)<\/title>/i);
  }
  t = cleanInline(t);
  if (t.length > 80) {
    t = t.substring(0, 80);
  }
  return t.length > 0 ? t : fallback;
}

function htmlToText(html: string): string {
  let s = html;
  s = s.replace(/<!--[\s\S]*?-->/g, '\n');
  s = s.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '\n');
  s = s.replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, '\n');
  s = s.replace(/<head\b[^>]*>[\s\S]*?<\/head>/gi, '\n');
  s = s.replace(/<\/(p|div|h[1-6]|li|tr|section|article|blockquote|pre|table)>/gi, '\n');
  s = s.replace(/<br\s*\/?>/gi, '\n');
  s = s.replace(/<(p|div|h[1-6]|li|tr|section|article|blockquote|pre|table)\b[^>]*>/gi, '\n');
  s = s.replace(/<[^>]+>/g, '');
  s = decodeEntities(s);
  s = s.replace(/\r\n?/g, '\n');
  s = s.replace(/[\t\u00A0\u3000 ]+/g, ' ');
  const lines = s.split('\n');
  const out: string[] = [];
  for (const line of lines) {
    const t = line.trim();
    if (t.length > 0) {
      out.push(t);
    }
  }
  return out.join('\n');
}

function normalizePlainText(raw: string): string {
  const s = stripBom(raw).replace(/\r\n?/g, '\n');
  const lines = s.split('\n');
  const out: string[] = [];
  for (const line of lines) {
    const t = line.trim();
    if (t.length > 0) {
      out.push(t);
    }
  }
  return out.join('\n');
}

function defaultTitle(bookName: string): string {
  const name = bookName.trim();
  if (name.length === 0) {
    return '正文';
  }
  const dot = name.lastIndexOf('.');
  if (dot > 0) {
    const base = name.substring(0, dot).trim();
    if (base.length > 0) {
      return base;
    }
  }
  return name;
}

function parentDir(path: string): string {
  const idx = path.lastIndexOf('/');
  if (idx <= 0) {
    return '';
  }
  return path.substring(0, idx);
}

function parentDirOfUrl(baseDir: string, href: string): string {
  let h = href;
  const hashIdx = h.indexOf('#');
  if (hashIdx >= 0) {
    h = h.substring(0, hashIdx);
  }
  const queryIdx = h.indexOf('?');
  if (queryIdx >= 0) {
    h = h.substring(0, queryIdx);
  }
  h = decodeEntities(h);
  h = safeDecodeUri(h);
  h = h.replace(/\\/g, '/');
  let combined = '';
  if (h.startsWith('/')) {
    combined = h.substring(1);
  } else if (baseDir.length > 0) {
    combined = `${baseDir}/${h}`;
  } else {
    combined = h;
  }
  const parts = combined.split('/');
  const stack: string[] = [];
  for (const part of parts) {
    if (part.length === 0 || part === '.') {
      continue;
    }
    if (part === '..') {
      if (stack.length > 0) {
        stack.pop();
      }
      continue;
    }
    stack.push(part);
  }
  return stack.join('/');
}

function isHtmlMedia(mediaType: string, path: string): boolean {
  if (path.length === 0) {
    return false;
  }
  const mt = mediaType.toLowerCase();
  if (mt.indexOf('html') >= 0 || mt.indexOf('xhtml') >= 0) {
    return true;
  }
  const lower = path.toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.xhtml') || lower.endsWith('.htm');
}

function splitLongText(text: string, target: number): string[] {
  const chunks: string[] = [];
  let rest = text.trim();
  const minCut = Math.floor(target * 0.6);
  while (rest.length > target) {
    let cut = target;
    for (let i = target; i >= minCut; i--) {
      const ch = rest.charAt(i - 1);
      if (ch === '。' || ch === '！' || ch === '？' || ch === '.' || ch === '!' || ch === '?' ||
        ch === '；' || ch === ';' || ch === '，' || ch === ',' || ch === '\n') {
        cut = i;
        break;
      }
    }
    if (cut < 1) {
      cut = target;
    }
    const piece = rest.substring(0, cut).trim();
    if (piece.length > 0) {
      chunks.push(piece);
    }
    rest = rest.substring(cut).trim();
  }
  if (rest.length > 0) {
    chunks.push(rest);
  }
  return chunks;
}

function paginateText(chapterTitle: string, text: string, pages: BookPage[], target: number = PAGE_CHAR_TARGET): void {
  const charTarget = target > 0 ? target : PAGE_CHAR_TARGET;
  const paragraphs = text.split('\n');
  let buffer = '';
  const flush = (): void => {
    const trimmed = buffer.trim();
    if (trimmed.length > 0) {
      pages.push({ chapterTitle: chapterTitle, text: trimmed });
    }
    buffer = '';
  };
  for (const raw of paragraphs) {
    const para = raw.trim();
    if (para.length === 0) {
      continue;
    }
    if (para.length > charTarget) {
      flush();
      const chunks = splitLongText(para, charTarget);
      for (const chunk of chunks) {
        if (chunk.length > 0) {
          pages.push({ chapterTitle: chapterTitle, text: chunk });
        }
      }
      continue;
    }
    if (buffer.length === 0) {
      buffer = para;
    } else if (buffer.length + 1 + para.length <= charTarget) {
      buffer = `${buffer}\n${para}`;
    } else {
      flush();
      buffer = para;
    }
  }
  flush();
}

function paginateChapters(chapters: BookChapter[], target: number): BookPage[] {
  const pages: BookPage[] = [];
  for (const ch of chapters) {
    paginateText(ch.title, ch.text, pages, target);
  }
  return pages;
}

function isTextCandidate(bookName: string, headAscii: string): boolean {
  const lower = bookName.toLowerCase();
  if (lower.endsWith('.txt') || lower.endsWith('.html') || lower.endsWith('.htm') || lower.endsWith('.xhtml')) {
    return true;
  }
  if (headAscii.indexOf('\u0000') >= 0) {
    return false;
  }
  const trimmed = headAscii.trim().toLowerCase();
  if (trimmed.indexOf('<html') >= 0 || trimmed.indexOf('<!doctype html') >= 0 ||
    trimmed.indexOf('<body') >= 0 || trimmed.indexOf('<p') >= 0) {
    return true;
  }
  return false;
}

/** EPUB / 纯文本解析与分页 */
export class EpubReader {
  /** 按字号重新分页：字号越大每页字符越少（19 号约 720 字） */
  static reflow(chapters: BookChapter[], fontSize: number): BookPage[] {
    const base = 19;
    const safeSize = fontSize > 0 ? fontSize : base;
    const ratio = base / safeSize;
    let target = Math.round(PAGE_CHAR_TARGET * ratio * ratio);
    if (target < 300) {
      target = 300;
    }
    if (target > 1200) {
      target = 1200;
    }
    return paginateChapters(chapters, target);
  }

  static async parse(zipPath: string, extractDir: string, bookName: string = ''): Promise<ParsedBook> {
    const head = readHead(zipPath, 160);
    if (head.length === 0) {
      throw new Error('书籍文件为空');
    }
    const headAscii = asciiOf(head, 0, head.length);
    if (headAscii.indexOf('%PDF') === 0) {
      throw new Error('暂不支持此格式（当前支持 EPUB 文本阅读）');
    }
    if (headAscii.indexOf('BOOKMOBI') >= 0 || headAscii.indexOf('TEXtREAd') >= 0) {
      throw new Error('暂不支持此格式（当前支持 EPUB 文本阅读）');
    }
    const isZip = head.length >= 2 && head[0] === 0x50 && head[1] === 0x4B;
    if (isZip) {
      return await EpubReader.parseEpub(zipPath, extractDir, bookName);
    }
    if (isTextCandidate(bookName, headAscii)) {
      return EpubReader.parsePlainText(zipPath, bookName);
    }
    throw new Error('暂不支持此格式（当前支持 EPUB 文本阅读）');
  }

  private static parsePlainText(filePath: string, bookName: string): ParsedBook {
    let raw = '';
    try {
      raw = fs.readTextSync(filePath);
    } catch (e) {
      throw new Error('读取文本文件失败');
    }
    raw = stripBom(raw);
    const lower = bookName.toLowerCase();
    let title = defaultTitle(bookName);
    let content = '';
    const looksHtml = lower.endsWith('.html') || lower.endsWith('.htm') || lower.endsWith('.xhtml') ||
      /<html\b|<body\b/i.test(raw);
    if (looksHtml) {
      const t = extractTitle(raw, '');
      if (t.length > 0) {
        title = t;
      }
      content = htmlToText(raw);
    } else {
      content = normalizePlainText(raw);
    }
    const chapters: BookChapter[] = [{ title: title, text: content }];
    const pages = paginateChapters(chapters, PAGE_CHAR_TARGET);
    if (pages.length === 0) {
      throw new Error('未找到可读的文本内容');
    }
    return { title: title, pages: pages, chapters: chapters, chapterCount: 1 };
  }

  private static async parseEpub(zipPath: string, extractDir: string, bookName: string): Promise<ParsedBook> {
    ensureExtractDir(extractDir);
    const containerPath = `${extractDir}/META-INF/container.xml`;
    let alreadyExtracted = false;
    try {
      alreadyExtracted = fs.accessSync(containerPath);
    } catch (e) {
      alreadyExtracted = false;
    }
    if (!alreadyExtracted) {
      try {
        await zlib.decompressFile(zipPath, `${extractDir}/`, {});
      } catch (e) {
        const err = e as Error;
        throw new Error(`EPUB 解压失败：${err.message ? err.message : '文件可能已损坏'}`);
      }
    }
    let containerXml = '';
    try {
      if (!fs.accessSync(containerPath)) {
        throw new Error('missing');
      }
      containerXml = fs.readTextSync(containerPath);
    } catch (e) {
      throw new Error('暂不支持此格式（当前支持 EPUB 文本阅读）');
    }
    let fullPath = firstGroup(containerXml, /<rootfile\b[^>]*full-path\s*=\s*"([^"]+)"/i);
    if (fullPath.length === 0) {
      fullPath = firstGroup(containerXml, /<rootfile\b[^>]*full-path\s*=\s*'([^']+)'/i);
    }
    fullPath = decodeEntities(fullPath).trim();
    if (fullPath.length === 0) {
      throw new Error('EPUB 解析失败：缺少内容清单路径');
    }
    const opfPath = parentDirOfUrl('', fullPath);
    let opf = '';
    try {
      const opfFile = `${extractDir}/${opfPath}`;
      if (!fs.accessSync(opfFile)) {
        throw new Error('missing');
      }
      opf = fs.readTextSync(opfFile);
    } catch (e) {
      throw new Error('EPUB 解析失败：无法读取内容清单');
    }
    if (opf.trim().length === 0) {
      throw new Error('EPUB 解析失败：内容清单为空');
    }
    const opfDir = parentDir(opfPath);

    const manifestMap: Map<string, ManifestItem> = new Map<string, ManifestItem>();
    const manifestList: ManifestItem[] = [];
    const itemRe = /<item\b[^>]*>/gi;
    let im = itemRe.exec(opf);
    while (im !== null) {
      const tag = im[0];
      const id = decodeEntities(attrValue(tag, 'id')).trim();
      const href = attrValue(tag, 'href').trim();
      const mediaType = attrValue(tag, 'media-type').trim();
      if (id.length > 0 && href.length > 0) {
        const item: ManifestItem = { id: id, href: href, mediaType: mediaType };
        manifestMap.set(id, item);
        manifestList.push(item);
      }
      im = itemRe.exec(opf);
    }

    const docPaths: string[] = [];
    const spineXml = firstGroup(opf, /<spine\b[^>]*>([\s\S]*?)<\/spine>/i);
    if (spineXml.length > 0) {
      const refRe = /<itemref\b[^>]*>/gi;
      let rm = refRe.exec(spineXml);
      while (rm !== null && docPaths.length < MAX_SPINE_DOCS) {
        const idref = decodeEntities(attrValue(rm[0], 'idref')).trim();
        if (idref.length > 0) {
          const mi = manifestMap.get(idref);
          if (mi !== undefined) {
            const p = parentDirOfUrl(opfDir, mi.href);
            if (isHtmlMedia(mi.mediaType, p)) {
              docPaths.push(p);
            }
          }
        }
        rm = refRe.exec(spineXml);
      }
    }
    if (docPaths.length === 0) {
      for (const mi of manifestList) {
        if (docPaths.length >= MAX_SPINE_DOCS) {
          break;
        }
        const p = parentDirOfUrl(opfDir, mi.href);
        if (isHtmlMedia(mi.mediaType, p)) {
          docPaths.push(p);
        }
      }
    }

    const metaTitle = cleanInline(firstGroup(opf, /<dc:title\b[^>]*>([\s\S]*?)<\/dc:title>/i));
    const title = metaTitle.length > 0 ? metaTitle : defaultTitle(bookName);
    const chapters: BookChapter[] = [];
    let chapterCount = 0;
    for (let i = 0; i < docPaths.length; i++) {
      const docFile = `${extractDir}/${docPaths[i]}`;
      let html = '';
      try {
        if (!fs.accessSync(docFile)) {
          continue;
        }
        html = fs.readTextSync(docFile);
      } catch (e) {
        continue;
      }
      if (html.trim().length === 0) {
        continue;
      }
      const fallbackTitle = `第 ${i + 1} 节`;
      let chapterTitle = extractTitle(html, fallbackTitle);
      if (chapterTitle === title) {
        chapterTitle = fallbackTitle;
      }
      const text = htmlToText(html);
      if (text.length === 0) {
        continue;
      }
      chapters.push({ title: chapterTitle, text: text });
      chapterCount++;
    }
    const pages = paginateChapters(chapters, PAGE_CHAR_TARGET);
    if (pages.length === 0) {
      throw new Error('EPUB 中未找到可读的文本内容');
    }
    return { title: title, pages: pages, chapters: chapters, chapterCount: chapterCount };
  }
}
