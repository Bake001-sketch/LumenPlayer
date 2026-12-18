import { http } from '@kit.NetworkKit';

export interface HttpResult {
  status: number;
  body: string;
}

/**
 * 通用 HTTP 请求封装。
 * method 传字符串以便支持 WebDAV 的 PROPFIND 等非标准枚举方法。
 */
export async function httpRequest(
  url: string,
  method: string,
  headers: Record<string, string>,
  body: string = '',
  timeoutMs: number = 15000
): Promise<HttpResult> {
  const req = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: method as http.RequestMethod,
      header: headers,
      extraData: body.length > 0 ? body : undefined,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs,
      usingCache: false
    };
    const resp = await req.request(url, options);
    let text = '';
    if (typeof resp.result === 'string') {
      text = resp.result as string;
    } else {
      text = JSON.stringify(resp.result);
    }
    return { status: resp.responseCode, body: text };
  } finally {
    req.destroy();
  }
}
