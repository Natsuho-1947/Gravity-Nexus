/**
 * PR #23（Phase 4 Slice 1）：SHA-256 摘要工具（@kit.CryptoArchitectureKit）。
 * 上传前本地计算、下载后本地复核；测试可注入 Sha256Hook（无系统能力也能跑状态机）。
 */
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export class Sha256Hook {
  static impl: ((bytes: Uint8Array) => Promise<string>) | null = null;
}

// 返回小写十六进制摘要
export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  if (Sha256Hook.impl !== null) {
    return (await Sha256Hook.impl(bytes)).toLowerCase();
  }
  try {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    await md.update({ data: bytes });
    const digest: cryptoFramework.DataBlob = await md.digest();
    let out: string = '';
    for (let i = 0; i < digest.data.length; i++) {
      const b: number = digest.data[i];
      out += (b < 16 ? '0' : '') + b.toString(16);
    }
    return out;
  } catch (err) {
    throw new Error('本地 SHA-256 计算失败');
  }
}
