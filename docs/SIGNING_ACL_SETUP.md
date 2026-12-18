# Fold S 签名与 ACL 配置说明（跨端剪贴板同步）

> 适用：在 Fold S 真机上验证「跨端剪贴板同步（Fold S ↔ Mac）」时，鸿蒙端需要 **受限于 ACL 的 `ohos.permission.READ_PASTEBOARD`** 才能在回前台/保活状态下静默读取本机系统剪贴板。
> 本文只描述**本机签名配置与验证步骤**，本地证书与 `.p7b` / `.p12` 签名材料**严禁入库**。

## 1. 背景：为什么需要 ACL

- API 12 起，应用**读取**系统剪贴板受管控：不带权限时只能通过系统安全控件 `PasteButton`（用户显式点击）拿到剪贴板数据；直接调用 `getData()` 会被系统拒绝。
- **Mac → Fold S（写入 Fold S 剪贴板）**通过 `setData()` 实现，不依赖该 ACL 权限；但 **Fold S → Mac（Fold S 复制后切回前台/后台自动读取并回传给 Mac）** 必须声明 `ohos.permission.READ_PASTEBOARD`。
- 该权限属于**受限权限（ACL）**：`module.json5` 里声明后，签名用的 Profile 必须在其 `acls.allowed-acls` 中包含同名权限，否则安装阶段直接失败：

```
code:9568289
error: install failed due to grant request permissions failed.
PermissionName: ohos.permission.READ_PASTEBOARD
```

## 2. 申请与生成（AGC）

1. HarmonyOS 开发者中心 → 开发者管理 → `ID、证书和 Profile` → `APP ID` → **ACL 权限** 页签 → 选择应用 → 申请 `ohos.permission.READ_PASTEBOARD`（填写使用场景：跨端剪贴板双向同步，需要自动化读取本机剪贴板变更）。
2. 审批通过后创建 **Debug Profile**，注意三处必须对齐：
   - **证书**：选已在 AGC 里、且**本地持有对应私钥（`.p12`）**的那张调试证书（例如本机自动生成的 `auto_debug_<teamId>`）。
     若选「新建证书」，会生成一张**新密钥对**的证书，本地没有对应私钥则无法签名。
   - **App ID**：必须等于工程 `apps/harmonyos7/AppScope/app.json5` 的 `bundleName`（当前为 `Gravity_Nexus.Natsuho.huawei`）。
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

## 4. 本机签名配置（勿提交入库）

仓库 `.gitignore` 已忽略 `*.p12` / `*.p7b` / `*.cer` / `*.csr`，但 `apps/harmonyos7/build-profile.json5` **本身受 Git 跟踪**；本机切换 `app.signingConfigs[0].material` 后请**不要将该本地签名字段改动提交进仓库**（可配合 `git update-index --skip-worktree apps/harmonyos7/build-profile.json5` 或拉取后本地覆盖）：

```json5
"certpath":  "<HOME>/.ohos/config/<your_debug_cert>.cer",    // 保持不变（证书未换）
"storeFile": "<HOME>/.ohos/config/<your_debug_key>.p12",     // 保持不变（私钥未换）
"profile":   "<HOME>/.ohos/config/<your_acl_debug>.p7b",     // 换成含 ACL 的 Profile
```

改前先备份：`cp build-profile.json5 build-profile.json5.bak`。

> 经验：若 AGC 里只改了 Profile 的绑定证书，**证书与 p12 都不用换**；只有当 Profile 绑到新证书时才需要新的 p12。

## 5. 包名与沙箱迁移说明

仓库 `main` 分支（[apps/harmonyos7/AppScope/app.json5](../apps/harmonyos7/AppScope/app.json5)）已将 `bundleName` 正式迁移为 `Gravity_Nexus.Natsuho.huawei`，与华为开发者中心 App ID 对齐：

- 新包名 = 全新应用沙箱：首次安装后服务器地址/Token、主题、剪贴板历史需重新配置；设备上旧包名 `com.gravity.nexus` 的应用数据仍保留（当前无自动跨包名迁移）。
- 若在其他设备/构建环境打包安装，需要将该设备 UDID 加入 AGC 调试设备列表重新下载含 `READ_PASTEBOARD` ACL 的 Debug Profile（或本地临时移除 `module.json5` 中的该权限进行无静默读降级编译）。

## 6. 验证清单

```bash
devecocli build
devecocli run --skip-build --device <device_id>   # 出现 "App installed successfully" 即 ACL 被接受
hdc -t <device_id> shell "bm dump -n Gravity_Nexus.Natsuho.huawei" | grep -A 6 READ_PASTEBOARD
```

安装成功即代表 Profile 的 ACL 生效（缺失时会在安装阶段报 `9568289`）。运行时再分别验证：
- **Fold S 复制 → 切回 GNX 前台（或直接点击首页粘贴按钮）** → 确认本机读取并自动同步到 Mac；
- **Mac 复制 → Fold S 自动拉取并提示** → 确认双端链路完整闭环。

## 7. 已知坑位

| 现象 | 原因 | 处理 |
|---|---|---|
| `9568289 grant request permissions failed` | Profile 的 `acls` 未包含该权限 | 重新申请/换含 ACL 的 Profile |
| `sign info inconsistent` | Profile 绑定证书与签名私钥不匹配 | 用「有私钥的那张证书」重建 Profile |
| 修改 `READ_PASTEBOARD` 后仍报错 | 工程声明了权限但 Profile 未覆盖 | Profile 的 ACL 必须覆盖 `module.json5` 所有声明权限 |
| 换包名后数据为空 | 新包名 = 新沙箱 | 重新配置服务器地址/Token；旧包数据仍在 |
