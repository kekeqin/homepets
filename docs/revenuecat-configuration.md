# RevenueCat 配置说明

拾星小宠的 Flutter 端使用 RevenueCat public SDK key 初始化购买 SDK。后端只在需要校验订阅状态、处理 webhook 或调用 RevenueCat REST API 时使用服务端 secret key。

## Flutter 开发/测试配置

当前开发和测试构建默认使用 RevenueCat Test Store public SDK key：

```text
test_NFtgmTDZrduESWajnYMSIvXsQeR
```

正常本地开发可以直接运行：

```bash
flutter run
```

如果需要显式指定使用 Test Store：

```bash
flutter run --dart-define=REVENUECAT_USE_TEST_STORE=true
```

`REVENUECAT_IOS_API_KEY` 或 `REVENUECAT_ANDROID_API_KEY` 如果被传成空字符串，代码会在非 release 构建中回退到 Test Store key，避免 paywall 显示“请通过 --dart-define 配置 RevenueCat public SDK key”。

注意：`--dart-define` 是编译期配置。修改 key 后需要完整停止 app 并重新 `flutter run`，hot reload 不会重新注入编译期环境变量。

## Flutter 生产配置

正式构建禁止使用 Test Store。iOS 正式工作流保留内置的公钥回退，个人 TestFlight 工作流要求显式提供 iOS 公钥。Android 未设置公钥时仅能验收免费功能。构建前在 `app/` 执行 `dart tool/check_release.dart ios` 或 `dart tool/check_release.dart android` 检查当前环境。公钥平台与应用须对应。[RevenueCat SDK 配置](https://www.revenuecat.com/docs/getting-started/configuring-sdk)

Android 可以通过根目录的 `scripts/build_android_release_apk.ps1` 或 `scripts/build_android_release_apk.sh` 构建。脚本会检查 `API_BASE_URL`、`REVENUECAT_ANDROID_API_KEY`、`REVENUECAT_ENTITLEMENT_ID` 和 `REVENUECAT_USE_TEST_STORE`。这些值请使用环境变量或直接传 `--dart-define`，同名值冲突会停止打包。未指定地址时使用正式服务。直接调用 Flutter 构建会跳过脚本预检。

```bash
flutter build ipa --dart-define=REVENUECAT_IOS_API_KEY=你的_ios_public_key
flutter build appbundle --dart-define=REVENUECAT_ANDROID_API_KEY=你的_android_public_key
```

如果 entitlement id 不是默认的 `premium`，构建时同时传入：

```bash
--dart-define=REVENUECAT_ENTITLEMENT_ID=你的_entitlement_id
```

## 后端配置

服务端验证订阅、同步会员状态和处理退款或过期事件时，需要以下配置。本地直接运行后端时填写 `backend/.env`。通过根目录 Docker Compose 部署时，将这些变量提供给运行 Compose 的进程，或通过 `docker compose --env-file` 指定部署环境文件。

```env
REVENUECAT_SECRET_API_KEY=
REVENUECAT_PROJECT_ID=
REVENUECAT_WEBHOOK_AUTH=
REVENUECAT_ENTITLEMENT_ID=premium
```

说明：

- `REVENUECAT_SECRET_API_KEY`：RevenueCat 服务端 secret key，通常以 `sk_` 开头，只能放后端。
- `REVENUECAT_PROJECT_ID` 预留给 REST API v2。当前订阅核验使用 v1 的订阅者查询。
- `REVENUECAT_WEBHOOK_AUTH`：RevenueCat webhook 的 Authorization header 校验值，建议使用长随机字符串。
- `REVENUECAT_ENTITLEMENT_ID`：与 RevenueCat Dashboard 中的 entitlement 保持一致，当前默认 `premium`。

### 内测与退款

启用个人内测的步骤见[内测准备](personal-testflight.md#构建与放量)。内测账号使用独立的购买编号。请在商店侧核对沙盒授权范围、应用与 webhook 环境，确认测试和正式账号没有被合并。相同的商店项目可能同时包含两种环境的数据。[RevenueCat 沙盒访问设置](https://www.revenuecat.com/docs/projects/sandbox-access)

同步返回 `synced=false` 时，应用只重试核验。用户关闭续订后，已付费的有效期仍然保留。客服退款和退款撤销会重新查询商店，遇到商店故障时允许重试。权益映射为空的退款通知还要匹配已知购买账号与商品，不能直接用于授权。[RevenueCat 通知字段](https://www.revenuecat.com/docs/integrations/webhooks/event-types-and-fields)

## 最佳实践

- Flutter 端只放 public SDK key。public SDK key 可以随 app 分发，但只能用于 SDK 初始化。
- secret key 只放后端 `.env` 或部署平台密钥管理中，不要写入 Flutter、前端资源或 git。
- Test Store key 只用于开发/测试。生产 iOS/Android 包使用各自平台的 RevenueCat public SDK key。
- 推荐 CI/CD 或 IDE run configuration 通过 `--dart-define` 注入生产 key，不要把正式 key 写死在业务代码里。
- 前端优先使用 `/api/auth/me` 返回的 `purchase_identity`。切换家庭、恢复购买或换设备时沿用服务端的购买编号。

## 常见问题

### Paywall 提示缺少 public SDK key

确认当前运行的是重新编译后的 app：

```bash
flutter clean
flutter pub get
flutter run
```

如果是 release 包，确认构建命令传入了对应平台 key。

### 本地想强制不用 Test Store

可以显式关闭测试 key 回退：

```bash
flutter run --dart-define=REVENUECAT_USE_TEST_STORE=false
```

这时必须同时传入当前平台 public SDK key，否则 paywall 会显示缺 key。

### 后端是否需要 public SDK key

不需要。public SDK key 属于 Flutter SDK 初始化配置；后端如需接入 RevenueCat，只使用 secret key、project id 和 webhook authorization。

## 官方参考

- RevenueCat SDK 配置：https://www.revenuecat.com/docs/getting-started/configuring-sdk
- RevenueCat API key 类型：https://www.revenuecat.com/docs/projects/authentication
- RevenueCat Test Store：https://www.revenuecat.com/docs/test-and-launch/sandbox/test-store
