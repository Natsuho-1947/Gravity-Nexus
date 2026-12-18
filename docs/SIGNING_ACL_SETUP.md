# Fold S 签名与 ACL 配置说明（跨端剪贴板同步）

> 适用：在 Fold S 真机上验证「跨端剪贴板同步（Mac ↔ Fold S）」时，鸿蒙端需要 **受限于 ACL 的 `ohos.permission.READ_PASTEBOARD`** 才能后台静默读取系统剪贴板。
> 本文只描述**本机配置步骤**，相关的签名材料与包名迁移**不入库**。

## 1. 背景：为什么需要 ACL

- API 12 起，应用读取系统剪贴板受管控：不带权限时只能通过系统安全控件 `PasteButton`（用户点击）拿到剪贴板数据；直接 `getData()` 会被拒。
- 跨端剪贴板需要「后台静默读取」（Mac 复制 → Fold S 自动拉取），因此必须声明 `ohos.permission.READ_PASTEBOARD`。
- 该权限属于**受限权限（ACL）**：`module.json5` 里声明后，签名用的 Profile 必须在其 `acls.allowed-acls` 中包含同名权限，否则安装阶段直接失败：

```
code:9568289
error: install failed due to grant request permissions failed.
PermissionName: ohos.permission.READ_PASTEBOARD
```

## 2. 申请与生成（AGC）

1. HarmonyOS 开发者中心 → 开发者管理 → `ID、证书和 Profile` → `APP ID` → **ACL 权限** 页签 → 选择应用 → 申请 `ohos.permission.READ_PASTEBOARD`（填写使用场景：跨端剪贴板后台同步，无法由用户每次手动点粘贴控件）。
2. 审批通过后创建 **Debug Profile**，注意三处必须对齐：
   - **证书**：选已在 AGC 里、且**本地持有对应私钥**的那张调试证书（本机为 `auto_debug_<teamId>`，叶子证书序列号 `09FD5312A1F6A7C6122E194885FA`）。
     若选「新建证书」，会生成一张**新密钥对**的证书，本地没有私钥则无法签名。
   - **App ID**：必须等于工程 `AppScope/app.json5` 的 `bundleName`。
   - **设备**：加入目标设备 UDID（`hdc shell bm get -u` 获取）。
3. 下载 `.p7b`，放到 `~/.ohos/config/`。

## 3. 自检 Profile（换签名前先验，避免白装）

```bash
# 1) 取出 profile 载荷中的 bundle / acls / 证书序列号
node -e '
const fs=require("fs");
const s=fs.readFileSync(process.env.HOME+"/.ohos/config/<profile>.p7b").toString("latin1");
const i=s.indexOf("{\"version-name\"");let d=0,e=-1;
for(let j=i;j<s.length;j++){const c=s[j];if(c==="{")d++;else if(c==="}"){d--;if(d===0){e=j;break;}}}
const j=JSON.parse(s.slice(i,e+1));
console.log("bundle:",j["bundle-info"]["bundle-name"]);
console.log("acls:",JSON.stringify(j.acls));
console.log("udid:",j["debug-info"]["device-ids"]);
fs.writeFileSync("/tmp/c.pem",j["bundle-info"]["development-certificate"]);
'
# 2) 证书序列号/指纹，与本地 .cer 叶子比对
openssl x509 -in /tmp/c.pem -noout -serial -fingerprint -sha256
```

判定标准：

| 检查项 | 期望 |
|---|---|
| `bundle-name` | 等于 `AppScope/app.json5` 的 `bundleName` |
| `acls.allowed-acls` | 含 `ohos.permission.READ_PASTEBOARD` |
| `debug-info.device-ids` | 含本机 UDID |
| 证书序列号/公钥 | 与本机 `.cer` 叶子一致（即私钥可签） |

## 4. 本机签名配置（不入库）

`build-profile.json5` 属于本机文件，**不随仓库同步**。切换 ACL Profile 只需改 `app.signingConfigs[0].material`：

```json5
"certpath":  "/…/.ohos/config/default_GNX_….cer",   // 保持不变（证书未换）
"storeFile": "/…/.ohos/config/default_GNX_….p12",   // 保持不变（私钥未换）
"profile":   "/…/.ohos/config/GNX剪贴板同步权限Debug.p7b", // 换成含 ACL 的 Profile
```

改前先备份：`cp build-profile.json5 build-profile.json5.bak`。

> 经验：若 AGC 里只改了 Profile 的绑定证书，**证书与 p12 都不用换**；只有当 profile 绑到新证书时才需要新的 p12。

## 5. 包名说明（当前仅在 Fold S 本地生效）

华为开发者中心的 App ID 为 `Gravity_Nexus.Natsuho.huawei`，与仓库默认 `com.gravity.nexus` 不同。在 Fold S 上验证 ACL 时采用如下本地约定：

- 本地把 `AppScope/app.json5` 的 `bundleName` 改为 `Gravity_Nexus.Natsuho.huawei`（**该改动未提交入库**，避免其他环境因缺少 ACL Profile 而无法安装）；
- 新包名 = 全新应用沙箱：服务器地址/Token、主题、剪贴板历史需重新配置；旧应用 `com.gravity.nexus` 及其数据仍保留在设备上，可随时回退。

若后续团队决定正式迁移包名，需要同时准备：

1. 提交 `AppScope/app.json5` 的 bundleName；
2. 为所有构建环境提供对应 App ID 的 ACL Profile（或提供不带该权限的降级版构建）；
3. 说明旧包名用户的本地数据迁移方案（当前无自动迁移）。

## 6. 验证清单

```bash
devecocli build
devecocli run --skip-build --device 127.0.0.1:46149   # 出现 "App installed successfully" 即 ACL 被接受
hdc -t 127.0.0.1:46149 shell "bm dump -n <bundleName>" | grep -A 6 READ_PASTEBOARD
```

安装成功即代表 Profile 的 ACL 生效（缺失时会在安装阶段报 `9568289`）。运行时再通过「Mac 复制 → Fold S 回前台自动拉取」确认静默读取实际可用。

## 7. 已知坑位

| 现象 | 原因 | 处理 |
|---|---|---|
| `9568289 grant request permissions failed` | Profile 的 `acls` 未包含该权限 | 重新申请/换含 ACL 的 Profile |
| `sign info inconsistent` | Profile 绑定证书与签名私钥不匹配 | 用「有私钥的那张证书」重建 Profile |
| 修改 `READ_PASTEBOARD` 后仍报错 | 工程声明了权限但 Profile 未覆盖 | Profile 的 ACL 必须覆盖 `module.json5` 所有声明权限 |
| 换包名后数据为空 | 新包名 = 新沙箱 | 重新配置服务器地址/Token；旧包数据仍在 |
