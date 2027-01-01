# Folio 官网

[下载页](https://foliopdfapp.com/#download) · [会员方案和摘录本预览](https://foliopdfapp.com/#pricing) · [安装与校验](https://foliopdfapp.com/#install)

官网使用 Cloudflare Workers、静态资源和一个带 SQLite 的 Durable Object。根目录的 Swift 项目可以独立构建。网站账户与 Mac 版的模型配置、阅读历史、PDF 和批注彼此独立。

## 用户能做什么

- 登录网站账户后即可免费下载 Mac 版，无需付费。安装包面向 Apple 芯片和 macOS 14 以上系统，采用本地签名，未经 Apple 公证。使用指南和校验文件可直接查看。
- 注册时填写昵称并使用通行密钥，也可以生成一串随机登录码。登录码只展示一次，请保存在密码管理器中。更换登录码会让其他设备退出登录。丢失两种凭据后无法通过昵称恢复。
- Folio Plus 月费 ¥9.9，年费 ¥99。每次购买只收一个周期的费用，到期手动续费。会员有效期从付款确认时开始，已有有效期则从到期日顺延。计算按北京时间的自然月或自然年进行，遇到没有对应日期的月份取当月末日。
- 会员从「我的账户」进入「我的摘录」，可手动保存、分类、检索和导出 Markdown。每个账户最多 500 条，每条正文最多 6,000 个字符。网页不会自动读取桌面端文档。会员到期后仍可查看、导出或删除已有摘录。公开预览使用应用内置样刊。
- 支付宝电脑网站支付和微信支付 Native 扫码共用一套订单记录。真实收款默认关闭，只有对应的商户配置和开关齐全后才显示可用渠道。Mac 版 1.2 继续免费。

## 本地运行

建议使用 Node.js 22.13 或更新的受支持版本。在本目录中执行以下命令。

```sh
npm ci
npm run dev
```

访问终端打印的本地地址。开发服务器使用本地数据库，拒绝创建真实支付订单。构建会生成 .site 目录，页面引用带内容摘要的脚本和样式。修改浏览器代码后重跑 npm run build 并刷新预览。开发时可以先不准备安装包，此时登录后的下载请求会提示文件暂时不可用。请用 Worker 启动网站，单独公开静态目录会跳过下载登录检查。

```sh
npm run check
npm run test:edge
```

第一条命令打包浏览器脚本，执行账户、会员、笔记和模拟支付测试，再对 Worker 进行部署预检。第二条命令在本机启动独立的 workerd 运行时，使用临时 SQLite 数据库、即时生成的测试密钥和本机模拟商户。测试不连接真实支付平台。

## 部署

生产绑定和以分为单位的价格位于 [wrangler.jsonc](wrangler.jsonc)。使用自己的域名时，需一起修改路由、SITE_ORIGIN、页面中的规范网址、商户辅助工具的部署目标及相关授权配置。通行密钥绑定网站域名，请在开放注册前选好正式域名。

部署前在本目录准备三个原始发布文件。生产构建会验证文件齐全并核对 SHA-256。官网不提供外部下载跳转。

```sh
mkdir -p public/downloads
gh release download v1.2 --repo kaimit/Folio --dir public/downloads --skip-existing \
  --pattern Folio-macOS-arm64.zip --pattern SHA256SUMS.txt --pattern Folio-1.2-guide.md
npm run check
npm run test:edge
npm run deploy
```

部署时使用已登录的 Cloudflare CLI。将密钥保存在 Worker Secrets 中，切勿放进 public、源码、开发截图或浏览器脚本。静态资源直接分发，账户和订单由服务端处理。SQLite 使用命名空间中的单个对象，适合当前规模。流量和存储额度见 [Workers 定价](https://developers.cloudflare.com/workers/platform/pricing/) 和 [Durable Objects 定价](https://developers.cloudflare.com/durable-objects/platform/pricing/)。

## 网站管理

[管理员使用指南](ADMIN.md) 包含首次登录、通行密钥、Mac 版下载统计、收入统计、用户与订单筛选和设备更换说明。管理员与读者账号分开验证。只读报表不会发起收款，也不发送付款提醒。

## 商户接入

详见[收款配置](PAYMENTS.md)。服务端按月卡和年卡的当前定价创建订单。只有支付平台签名通过且商户、订单、金额等数据一致后，系统才会在同一个数据库事务内登记支付并延长会员期。支付返回网页只用于展示订单状态。登录后可以主动查询未确认的订单。

### 数据边界

提供 Mac 安装包之前，Worker 会在服务端核验读者会话。仅按账户记录安装包版本与下载开始时间，后台展示近 90 个北京时间自然日的记录。旧记录在后续数据库访问时定期清理。下载表不保存原始会话、IP 地址、设备指纹或文档内容。直接从其他站点取得的文件不在统计范围内。

账户使用 HttpOnly 会话 Cookie，默认 30 天有效。数据库记录昵称、通行密钥公钥和计数器、登录码及会话摘要、会员到期时间、订单与用户手动存入的摘录。摘录按账户隔离，服务端可以读取，未实现端到端加密。请不要在网页中保存机密内容。付款信息由支付平台接收，网站不会收集银行卡号或支付密码。
