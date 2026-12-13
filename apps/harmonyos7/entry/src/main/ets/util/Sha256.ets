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

// 流式 SHA-256：分块 update，最后 digest（避免大文件整块进内存）
export class Sha256Stream {
  private md: cryptoFramework.Md | null = null;
  private hookParts: Uint8Array[] = [];
  private useHook: boolean = false;

  constructor() {
    if (Sha256Hook.impl !== null) {
      this.useHook = true;
    } else {
      try {
        this.md = cryptoFramework.createMd('SHA256');
      } catch (err) {
        throw new Error('本地 SHA-256 初始化失败');
      }
    }
  }

  async update(bytes: Uint8Array): Promise<void> {
    if (this.useHook) {
      this.hookParts.push(bytes);
      return;
    }
    try {
      await this.md!.update({ data: bytes });
    } catch (err) {
      throw new Error('本地 SHA-256 计算失败');
    }
  }

  async digest(): Promise<string> {
    if (this.useHook && Sha256Hook.impl !== null) {
      let total: number = 0;
      for (const p of this.hookParts) {
        total += p.length;
      }
      const all: Uint8Array = new Uint8Array(total);
      let off: number = 0;
      for (const p of this.hookParts) {
        all.set(p, off);
        off += p.length;
      }
      return (await Sha256Hook.impl(all)).toLowerCase();
    }
    try {
      const d: cryptoFramework.DataBlob = await this.md!.digest();
      let out: string = '';
      for (let i = 0; i < d.data.length; i++) {
        const b: number = d.data[i];
        out += (b < 16 ? '0' : '') + b.toString(16);
      }
      return out;
    } catch (err) {
      throw new Error('本地 SHA-256 计算失败');
    }
  }
}
