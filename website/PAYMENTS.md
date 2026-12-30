# Folio 收款配置

[Folio Plus](https://foliopdfapp.com/#pricing) 采用月卡 ¥9.9、年卡 ¥99 的手动续费方案。网站启用收款前可免费注册、下载应用和预览摘录本。仅有商户号还无法发起交易。

## 1. 准备商户材料

把密钥文件保存在自己 Mac 的私有目录中，放在 Git 仓库外。不要将密钥粘贴到聊天、Issue、网页或命令历史中。请勿在测试时替换正在使用的生产证书。

| 渠道 | 在哪里配置 | 需要准备的资料 |
| --- | --- | --- |
| 支付宝 | [支付宝开放平台](https://open.alipay.com/module/webApp) 中选择已开通电脑网站支付的应用，在 [商家平台](https://b.alipay.com/) 确认收款主体 | 应用 APPID、卖家 PID、应用私钥、支付宝公钥。使用 RSA2 公钥模式 |
| 微信支付 | [微信支付商户平台](https://pay.weixin.qq.com/) 的产品中心、账户中心和 API 安全 | 已绑定商户的 AppID、商户号、商户 API 证书序列号、商户 API 私钥、微信支付公钥 ID、微信支付公钥、API v3 密钥。需开通 Native 支付 |

支付宝的验签公钥来自支付宝。微信验签使用微信支付平台提供的公钥及其 PUB_KEY_ID。请勿使用自己的应用公钥代替平台公钥。微信 API v3 密钥请以本机纯文本文件形式提供，文件里只放这 32 个字符。此工具支持普通直连商户，不使用服务商模式。

## 2. 在本机配置

在 website 目录下运行。首次使用先完成 npm ci 和 Cloudflare 登录，并核对当前账户和 Worker 名称。

```sh
npx wrangler whoami
npm run merchant
```

选择 `both` 可同时配置两家，也可选择 `alipay` 或 `wechat`。逐项输入商户标识和密钥文件路径。工具会检查密钥格式并在内存中转换。只有输入界面提示的完整启用指令，才会将配置通过标准输入交给 Wrangler。目标为当前 Cloudflare 账户的 folio-pdf-app，成功写入后即可能接收真实付款。中途可按 Control+C 退出。

如需暂停新收款，运行同一命令并选择 `off`，确认后关闭新订单。该操作保留原商户配置，以便处理已经发生的付款。若需要撤销密钥，请在支付平台和 Cloudflare 分别操作。

## 3. 上线核验

- 确认收款主体和授权域名正确。根据商户后台要求配置线上应用网址。支付宝电脑网站支付的返回地址为 `https://foliopdfapp.com/api/pay/return`。
- 支付回调由后端下单时设置。支付宝为 `https://foliopdfapp.com/api/pay/alipay/notify`，微信为 `https://foliopdfapp.com/api/pay/wechat/notify`。不要为这些地址配置浏览器验证码或登录跳转。
- 刷新会员区，核对月卡、年卡和可用渠道。真实联调会产生真实订单。经付款人确认后再付款，并在商户后台比对金额、订单号、支付状态和会员到期时间。仅完成本地测试无法确认正式商户资质、授权域名或实际结算能力。
- 当用户付款后返回但状态尚未更新，可在「我的账户」的订单中选择「查询支付结果」。系统校验支付平台签名及金额后发放权益。重复回调不会重复延长会员期。
- 当前版本不做自动续订或自动退款。退款需在商户后台处理，退款后的会员期限需另行核对。微信 Native 需要使用微信扫描付款码，支付宝采用电脑网站收银台。

[支付宝官方 SDK 说明](https://github.com/alipay/alipay-sdk-nodejs-all) · [微信 Native 下单](https://pay.wechatpay.cn/doc/v3/merchant/4012791877) · [微信支付回调](https://pay.wechatpay.cn/doc/v3/merchant/4012791882) · [微信支付公钥注意事项](https://pay.wechatpay.cn/doc/v3/merchant/4054257713)
