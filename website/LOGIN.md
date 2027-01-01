# Folio 验证码登录

邮箱和短信可以分别开通。只部署代码不会启用真实发送。官网根据 `GET /api/session` 返回的 `loginMethods` 显示可用渠道，配置不完整或每日限额为 0 的渠道不会出现。没有可用渠道时仍可用通行密钥或登录码。

## 先在本机体验

在 website 目录安装依赖后运行 `npm run demo:otp`，也可在 Mac 上双击 [Folio 验证码预览.command](Folio%20验证码预览.command)。在弹窗里输入虚构邮箱（如 reader@example.test）或虚构的 11 位大陆手机号。点击「获取验证码」，再点下方本机收件箱的「填入验证码」。

预览只监听本机回环地址，使用独立的临时数据库。发送请求由 Miniflare 的测试服务接收，退出后本机演示数据清空。演示脚本和收件箱不会打包进官网。普通 `wrangler dev` 如果配置了真实发送凭据可能实际发信，演示请用上述预览命令。

## 如何保留原账户

- 新用户第一次成功验证后会自动获得免费账户，可在「我的账户」修改昵称。
- 已有用户先用原通行密钥或登录码登录，再在「我的账户」中点「绑定邮箱」或「绑定手机号」。需要在同一浏览器、同一登录会话中完成验证。
- 一种联系方式只能对应一个账户。若先用未绑定的另一种方式登录，会创建独立账户。系统不会自动合并账户或把会员、摘录和订单转给其他人。
- 管理员使用单独的认证流程。管理员报表不展示邮箱或手机号。

## 正式站发送配置

在仓库外创建仅自己可读的 JSON 文件。所有值为字符串。开一个渠道时仅保留对应的一组字段。以下是占位符，限额只是示例，启用前请按实际预算填写。

**邮箱**使用 [Resend](https://resend.com/docs/api-reference/emails/send-email)。先在 [Domains](https://resend.com/docs/dashboard/domains/introduction) 验证发件域名，建议使用单独的子域名和仅可发送邮件的密钥。发件地址只填邮箱本身。不要在验证邮件上启用点击或打开追踪。

```json
{
  "FOLIO_EMAIL_FROM": "login@notify.foliopdfapp.com",
  "RESEND_API_KEY": "<发送密钥>",
  "OTP_EMAIL_DAILY_LIMIT": "80"
}
```

**短信**使用[火山引擎国内短信](https://console.volcengine.com/sms/overview)。Folio 仅接收中国大陆 +86 手机号，在网站侧生成、核验 6 位数字，5 分钟有效。每次调用 [SendSms](https://docs.volcengine.com/docs/sms-service/send-sms-send-sms-1?lang=zh) 只发送给一个号码。手机号和验证码都放在 HTTPS 请求体中。

1. 在正确的火山引擎账号中开通「国内短信」，核对[按量资费](https://docs.volcengine.com/docs/sms-service/chinese-sms-1?lang=zh)，设置服务商侧费用控制。开通和发信分开进行。
2. 在「消息组管理」选择允许发送国内验证码的消息组，复制消息组 ID。按[签名规范](https://docs.volcengine.com/docs/sms-service/signature-mode-ration-specification?lang=zh)准备主体资质并申请签名。填写审核通过且允许该消息组使用的签名正文，省略【】。
3. 申请「国内验证码」模板，使用一个名为 `code` 的变量，文字中固定有效期 5 分钟。待[模板审核](https://docs.volcengine.com/docs/sms-service/template-mode-ration-specification?lang=zh)通过后填写模板 ID。建议模板为「您的验证码是 ${code}，5 分钟内有效。请勿向他人透露。如非本人操作，请忽略。」用于登录和绑定手机号。
4. 为服务端创建只允许短信发送的专用 IAM 凭据。不要复用主账号、开发环境或其他产品的通用密钥。Folio 固定请求 `sms.volcengineapi.com`，签名服务为 `volcSMS`，区域为 `cn-north-1`，接口版本为 `2020-01-01`。
5. 用下方字段配置。只有服务商返回无错误的响应和单个有效消息 ID 时，官网才会提示用户输入验证码。平台受理不代表终端已收到短信，请通过服务商发送记录核实。不要在日志中输出请求体。

```json
{
  "VOLC_SMS_ACCESS_KEY_ID": "<短信专用 Access Key ID>",
  "VOLC_SMS_ACCESS_KEY_SECRET": "<短信专用 Secret Access Key>",
  "VOLC_SMS_ACCOUNT": "<短信消息组 ID>",
  "VOLC_SMS_SIGN": "<审核通过的签名正文>",
  "VOLC_SMS_TEMPLATE_ID": "<ST_ 开头的验证码模板 ID>",
  "OTP_SMS_DAILY_LIMIT": "10"
}
```

### 检查和启用

在 website 目录运行。第一条只做本地格式检查。第二条才会向 Cloudflare 的 folio-pdf-app 提交所选配置，并允许访客实际发信。可以把两组字段放进同一个 JSON 对象。切勿将文件上传到 GitHub 或把密钥放入聊天、命令行参数、静态资源或 Wrangler 明文变量。

```sh
npm run otp:configure -- ~/private/folio-login.json
npm run otp:configure -- ~/private/folio-login.json --apply
```

配置脚本只允许验证码相关字段，通过标准输入提交 Worker Secrets。首启生成独立的账户识别密钥 `FOLIO_OTP_SECRET`，本机备份在 `~/Library/Application Support/Folio/Login/identity.key`。请另做安全备份。该密钥用于定位已验证的联系方式，不能当作普通发信密钥轮换。若丢失，需恢复原密钥才能用原来的联系方式定位账户。数据库固定了首次绑定时的密钥指纹，误配后会停止验证，避免建立重复账户。

发布后查看 [会话配置](https://foliopdfapp.com/api/session) 的 `loginMethods`。出现 `email` 或 `sms` 仅表示配置就绪。请用获准的收件地址或手机测试真实送达、验证、退出和重新登录。不要把真实验证码写入测试报告。

### 限额与停用

- 有效期 5 分钟，每次最多尝试 5 次，同一地址或号码每 60 秒最多发送一次，每小时 5 次，每 24 小时 10 次。按来源地址设置每小时 15 次的发送限制，来源标识每天更换。
- 全站按渠道分别设置每日限额，UTC 零点重置。发送前预占一次，超时或服务商报错也消耗次数。限额控制请求次数，不保证每条实际费用。生产前请在服务商设置自己的费用限制。
- 单独提交 `{"OTP_SMS_DAILY_LIMIT":"0"}` 或 `{"OTP_EMAIL_DAILY_LIMIT":"0"}` 即可关闭对应渠道。重新启用时提交该渠道完整配置。停用会影响仅绑定了该方式的用户，建议提前提醒绑定备用方式。不会清空账户资料。
