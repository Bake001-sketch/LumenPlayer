import { AppEnv } from '../../common/AppEnv';
import { httpRequest, HttpResult } from '../../common/HttpClient';

export interface JellyfinLoginResult {
  token: string;
  userId: string;
  name: string;
}

/** 规范化 Jellyfin 服务地址：去除首尾空白与末尾斜杠 */
export function jellyfinBaseUrl(url: string): string {
  let u = url.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

/** Jellyfin 登录辅助：POST {base}/Users/AuthenticateByName */
export class JellyfinAuth {
  static readonly VERSION: string = '0.1.0';

  static clientInfo(): string {
    return `MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="${AppEnv.deviceId}", Version="${JellyfinAuth.VERSION}"`;
  }

  static async login(serverUrl: string, username: string, password: string): Promise<JellyfinLoginResult> {
    const base = jellyfinBaseUrl(serverUrl);
    const user = username.trim();
    if (base.length === 0) {
      throw new Error('请输入服务器地址');
    }
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      throw new Error('服务器地址需以 http:// 或 https:// 开头');
    }
    if (user.length === 0) {
      throw new Error('请输入用户名');
    }
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Authorization': JellyfinAuth.clientInfo()
    };
    const payload: Record<string, string> = {
      'Username': user,
      'Pw': password
    };
    let res: HttpResult;
    try {
      res = await httpRequest(`${base}/Users/AuthenticateByName`, 'POST', headers, JSON.stringify(payload), 15000);
    } catch (err) {
      const e = err as Error;
      throw new Error(`无法连接服务器：${e.message ? e.message : '网络错误'}`);
    }
    if (res.status === 401) {
      throw new Error('登录失败：用户名或密码错误');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`登录失败：HTTP ${res.status}`);
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(res.body) as Object;
    } catch (e) {
      throw new Error('登录响应解析失败');
    }
    if (!parsed || typeof parsed !== 'object') {
      throw new Error('登录响应解析失败');
    }
    const rec = parsed as Record<string, Object>;
    const rawToken = rec['AccessToken'];
    const token = rawToken !== undefined && rawToken !== null && typeof rawToken === 'string' ? rawToken as string : '';
    let userId = '';
    let name = '';
    const rawUser = rec['User'];
    if (rawUser !== undefined && rawUser !== null && typeof rawUser === 'object') {
      const urec = rawUser as Record<string, Object>;
      const rawId = urec['Id'];
      if (rawId !== undefined && rawId !== null && typeof rawId === 'string') {
        userId = rawId as string;
      }
      const rawName = urec['Name'];
      if (rawName !== undefined && rawName !== null && typeof rawName === 'string') {
        name = rawName as string;
      }
    }
    if (token.length === 0 || userId.length === 0) {
      throw new Error('登录响应异常：缺少用户信息');
    }
    return {
      token: token,
      userId: userId,
      name: name.length > 0 ? name : user
    };
  }
}
