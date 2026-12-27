## 拾星小宠

当前版本提供个人自我照顾和家庭养宠两种空间。个人用户通过完成日常小事带星芽旅行、读故事和装扮房间；旧家庭仍可使用原来的成员、任务和宠物。当前实施范围和上架顺序见[实施计划](plan.md)，iOS 真机流程见[TestFlight 验收](docs/personal-testflight.md)。

## 运行与升级

- 首次升级需重新登录一次。旧版登录记录没有服务地址，新版会清除旧的登录令牌与到期时间。此后按 API 地址分别保存会话。请填写最终 HTTPS 地址，接口请求不会自动跟随重定向。
- 验收真实短信、Apple 注销和购买前，在 `backend/` 运行 `uv run --frozen python -m app.core.release_check`。内测先按[内测准备步骤](docs/personal-testflight.md#构建与放量)配置独立的后端，再创建测试账号。开发机可以沿用本地模拟设置。
- 单机开发可在 `backend/` 运行 `uv sync` 和 `uv run uvicorn app.main:app --reload`。Flutter 在 `app/` 下运行。后端测试在 `backend/` 执行 `uv run pytest`，测试请求与启动迁移均使用隔离测试库。
- 根目录 Compose 使用生产配置。启动之前通过运行环境提供私有 `SECRET_KEY`，并提供 `POSTGRES_PASSWORD`。数据库端口默认只绑定本机，已有远程数据库运维入口可显式设置 `POSTGRES_BIND_ADDRESS`。签名密钥生成方式见 [backend/.env.example](backend/.env.example)。升级已有部署时沿用现有私有密钥，更换密钥会使已签发的会话失效。
- 根目录 Compose 从运行环境读取 RevenueCat 的项目、密钥、webhook 验证值和权益 ID。启用付费内容时按 [backend/.env.example](backend/.env.example) 填写。
- 单独运行后端镜像时，默认 SQLite 数据目录为 `/app/data`。把具名卷挂载到该目录可在替换容器后保留数据。
- `backend/docker-compose.yml` 用于本地开发。PostgreSQL 18 的具名卷应挂载到 `/var/lib/postgresql`。如果以前用这份开发配置启动过数据库，先从旧实例导出并核实数据，再切换卷。旧版子目录挂载可能将实际数据库留在匿名卷中。
- Android 调试使用 debug 构建。签发 Android 内测或上架包时，在已被 Git 忽略的 `app/android/key.properties` 提供 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`；相对密钥库路径以 `app/android/app/` 为起点。缺少签名配置时，release 产物为未签名包。发布环境的 API 使用 HTTPS。

## 首页加载与升级验证

本轮优化的基线、测量条件、并发边界和升级步骤见[工程复盘](docs/engineering-review.md)。家庭任务的对照脚本在 [backend/benchmarks/task_history.py](backend/benchmarks/task_history.py)。

- 家庭首页并行读取家庭资料和任务。家庭资料中的 `members` 与 `pets` 来自同一次查询，每位成员取本家庭最新的宠物。需要完整宠物列表时仍可调用原来的 `/api/families/{id}/pets`。新版客户端连接旧后端时会补查缺少的列表。
- 个人首页的被动刷新会共享正在进行的请求。打卡等操作成功后会重新查询，防止较早的结果覆盖新进度。支持 gzip 的客户端可以接收压缩的 API 查询结果，压缩门槛为 2 KiB。
- 首次启动会为任务、完成记录、宠物和旅行表补建组合索引。已有 PostgreSQL 大表建立索引时可能暂时阻塞写入，建议在低峰升级。原有记录和旧索引会保留。
- 在 `backend/` 执行 `uv run pytest app/tests/test_family.py app/tests/test_task.py app/tests/test_personal.py app/tests/test_database_migration.py` 可检查查询量、返回内容和旧库升级。在 `app/` 执行 `flutter test test/providers/ test/screens/home/home_scene_game_test.dart test/screens/personal/` 可检查请求次数、账号切换和场景加载。
- 需要验证 PostgreSQL 时，启动 Docker，在 `backend/` 运行 `uv run pytest --postgres`。测试使用临时的 `postgres:18-alpine` 容器、随机本机端口和独立的数据库模式，正常退出后容器自动移除。SQLite 专属迁移用例继续使用临时 SQLite 文件。
- Android 使用 Flutter 3.44 及以上版本，按 `app/pubspec.lock` 安装依赖。运行 `flutter build apk --release --target-platform android-arm,android-arm64 --split-per-abi` 可分别检查 32 位和 64 位 ARM 构建。构建、数据库和模拟器验证结果见[性能复测记录](docs/performance-checks.md)。

<details>
<summary>家庭版早期需求记录</summary>

## 介绍
一款以家庭为主的宠物养成系统，可以帮助家长更好的与孩子进行沟通交流。家长与孩子之间可以进行多种互动。主要以完成各项任务来对宠物进行喂养，使宠物进行升级。这款软件可以有效提高家庭氛围，以及家长与孩子之间的互动。不仅可以使家长能监督孩子，也可以是孩子监督家长，使家庭更加和谐。父母与孩子之间形成一种相互进步的状态。


## 功能
### 0. Onboard 界面
3 - 5 个界面介绍我们的应用程序 features （仅在第一次打开）

### 1.注册登录
用手机号注册登录
新用户登录进去之后在主界面显示多种宠物的各种形态。

### 2.家庭组
2.1
登录人员为管理员，管理员可以添加或者删除家庭成员（包括大人小孩）来形成一个家庭组。
2.2
管理员可以对各项任务进行设置，包括任务的内容和分数。
2.3
管理员可以直接对家庭成员进行增减，包含相关人员宠物的增加和删除。
2.3
管理员添加家庭组成员之后，自动添加相关成员的宠物。
2.4
家庭成员需要上传可选的头像，如果没有上传则采用默认头像。

### 3.主界面
主界面显示家庭组成员的宠物喂养进度及下方的各种功能按钮，包括：宠物喂养，星愿屋，抽奖界面，家庭组管理，个人信息。

### 4.宠物养成系统
管理员可以设置任务，包括任务所获得的积分数量。通过各项任务加减分对宠物进行喂养，得到的分数直接喂给宠物。

### 5.星愿屋


### 5.抽奖界面
奖品设置可以为额外的积分或者各种现实奖励。获得的积分奖励直接喂养给宠物。

### 6.个人账号信息
包含个人信息及各项设置

## 技术方案
### 服务端
1. python
2. postgres18
3. fastapi
4. sqlmodel
5. uv (包管理)
6. docker 
7. restful

### 客户端
1. flutter （最新）

## 其他
采用最佳实践
TDD 驱动
Clean code

## 产品 / UI / UX 视角
乔布斯

## 目录结构
backend 为后端 python 程序
app 为 flutter 程序

## 依赖问题
如果某个依赖没有安装，例如 uv flutter 等，请你指导我进行安装，或者询问我之后自动安装。
</details>
