import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/** 已保存的 Jellyfin 账号（保存登录凭据以支持切换账号后 token 过期时自动重新登录） */
export interface JellyfinAccount {
  id: string;
  sourceId: string;
  name: string;
  serverUrl: string;
  username: string;
  password: string;
  token: string;
  userId: string;
  lastUsed: number;
}

/** 多用户账号持久化：`${AppEnv.filesDir}/accounts.json` */
export class AccountStore {
  static readonly FILE_NAME: string = 'accounts.json';

  private static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${AccountStore.FILE_NAME}`;
  }

  static newId(): string {
    return `acc_${Date.now().toString(36)}${Math.floor(Math.random() * 100000).toString(36)}`;
  }

  private static readString(rec: Record<string, Object>, key: string): string {
    const v = rec[key];
    if (v !== undefined && v !== null && typeof v === 'string') {
      return v as string;
    }
    return '';
  }

  private static readNumber(rec: Record<string, Object>, key: string): number {
    const v = rec[key];
    if (v !== undefined && v !== null && typeof v === 'number') {
      return v as number;
    }
    return 0;
  }

  static trimUrl(url: string): string {
    let u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  private static urlKey(url: string): string {
    return AccountStore.trimUrl(url).toLowerCase();
  }

  private static sameIdentity(a: JellyfinAccount, b: JellyfinAccount): boolean {
    if (a.sourceId !== b.sourceId) {
      return false;
    }
    if (AccountStore.urlKey(a.serverUrl) === AccountStore.urlKey(b.serverUrl) &&
      a.username.length > 0 && a.username.toLowerCase() === b.username.toLowerCase()) {
      return true;
    }
    if (a.userId.length > 0 && b.userId.length > 0 &&
      AccountStore.urlKey(a.serverUrl) === AccountStore.urlKey(b.serverUrl) &&
      a.userId === b.userId) {
      return true;
    }
    return a.userId.length > 0 && a.userId === b.userId && a.username.toLowerCase() === b.username.toLowerCase();
  }

  static load(): JellyfinAccount[] {
    const out: JellyfinAccount[] = [];
    const path = AccountStore.filePath();
    if (path.length === 0) {
      return out;
    }
    try {
      if (!fs.accessSync(path)) {
        return out;
      }
      const text = fs.readTextSync(path);
      if (!text || text.trim().length === 0) {
        return out;
      }
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      const arr = parsed as Object[];
      for (const item of arr) {
        if (item === undefined || item === null || typeof item !== 'object') {
          continue;
        }
        const rec = item as Record<string, Object>;
        const sourceId = AccountStore.readString(rec, 'sourceId');
        const serverUrl = AccountStore.trimUrl(AccountStore.readString(rec, 'serverUrl'));
        const username = AccountStore.readString(rec, 'username');
        const password = AccountStore.readString(rec, 'password');
        const token = AccountStore.readString(rec, 'token');
        const userId = AccountStore.readString(rec, 'userId');
        if (sourceId.length === 0 || serverUrl.length === 0) {
          continue;
        }
        if (username.length === 0 && userId.length === 0) {
          continue;
        }
        let id = AccountStore.readString(rec, 'id');
        if (id.length === 0) {
          id = AccountStore.newId();
        }
        const rawName = AccountStore.readString(rec, 'name');
        let name = rawName;
        if (name.length === 0) {
          name = username.length > 0 ? username : 'Jellyfin 账号';
        }
        out.push({
          id: id,
          sourceId: sourceId,
          name: name,
          serverUrl: serverUrl,
          username: username,
          password: password,
          token: token,
          userId: userId,
          lastUsed: AccountStore.readNumber(rec, 'lastUsed')
        });
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  static saveAll(list: JellyfinAccount[]): void {
    const path = AccountStore.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const rows: Record<string, Object>[] = [];
      for (const a of list) {
        const row: Record<string, Object> = {
          'id': a.id,
          'sourceId': a.sourceId,
          'name': a.name,
          'serverUrl': a.serverUrl,
          'username': a.username,
          'password': a.password,
          'token': a.token,
          'userId': a.userId,
          'lastUsed': a.lastUsed
        };
        rows.push(row);
      }
      AppEnv.writeText(path, JSON.stringify(rows));
    } catch (e) {
      // 持久化失败不影响当前会话
    }
  }

  static listAll(): JellyfinAccount[] {
    return AccountStore.load();
  }

  static listForSource(sourceId: string): JellyfinAccount[] {
    const out: JellyfinAccount[] = [];
    const all = AccountStore.load();
    for (const a of all) {
      if (a.sourceId === sourceId) {
        out.push(a);
      }
    }
    out.sort((a: JellyfinAccount, b: JellyfinAccount): number => b.lastUsed - a.lastUsed);
    return out;
  }

  /** 新增或更新账号（按 serverUrl + username 或 userId 去重），返回持久化后的账号 */
  static upsert(account: JellyfinAccount): JellyfinAccount {
    const list = AccountStore.load();
    const next: JellyfinAccount[] = [];
    let saved: JellyfinAccount | undefined = undefined;
    for (const a of list) {
      if (AccountStore.sameIdentity(a, account)) {
        if (!saved) {
          const merged: JellyfinAccount = {
            id: a.id,
            sourceId: account.sourceId,
            name: account.name.length > 0 ? account.name : a.name,
            serverUrl: AccountStore.trimUrl(account.serverUrl),
            username: account.username.length > 0 ? account.username : a.username,
            password: account.password.length > 0 ? account.password : a.password,
            token: account.token,
            userId: account.userId.length > 0 ? account.userId : a.userId,
            lastUsed: account.lastUsed > 0 ? account.lastUsed : a.lastUsed
          };
          saved = merged;
          next.push(merged);
        }
      } else {
        next.push(a);
      }
    }
    if (!saved) {
      const fresh: JellyfinAccount = {
        id: account.id.length > 0 ? account.id : AccountStore.newId(),
        sourceId: account.sourceId,
        name: account.name.length > 0 ? account.name : (account.username.length > 0 ? account.username : 'Jellyfin 账号'),
        serverUrl: AccountStore.trimUrl(account.serverUrl),
        username: account.username,
        password: account.password,
        token: account.token,
        userId: account.userId,
        lastUsed: account.lastUsed > 0 ? account.lastUsed : Date.now()
      };
      saved = fresh;
      next.push(fresh);
    }
    AccountStore.saveAll(next);
    return saved;
  }

  static remove(id: string): JellyfinAccount[] {
    const list = AccountStore.load();
    const next: JellyfinAccount[] = [];
    for (const a of list) {
      if (a.id !== id) {
        next.push(a);
      }
    }
    AccountStore.saveAll(next);
    return next;
  }

  static touch(id: string): void {
    const list = AccountStore.load();
    const next: JellyfinAccount[] = [];
    for (const a of list) {
      if (a.id === id) {
        next.push({
          id: a.id,
          sourceId: a.sourceId,
          name: a.name,
          serverUrl: a.serverUrl,
          username: a.username,
          password: a.password,
          token: a.token,
          userId: a.userId,
          lastUsed: Date.now()
        });
      } else {
        next.push(a);
      }
    }
    AccountStore.saveAll(next);
  }
}
