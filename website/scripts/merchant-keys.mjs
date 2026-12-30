import {createPrivateKey, createPublicKey} from 'node:crypto';
import {readFileSync, realpathSync, statSync} from 'node:fs';
import {resolve, sep} from 'node:path';
import {homedir} from 'node:os';

export function keyContents(path, projectRoot) {
  const file = realpathSync(resolve(path.trim().replace(/^~\//,homedir() + '/')));
  if (file.startsWith(realpathSync(projectRoot) + sep)) throw Error('商户密钥文件请放在 Git 仓库之外。');
  const stat = statSync(file);
  if (!stat.isFile() || stat.size > 65536) throw Error('请指定 64 KiB 以内的普通文本文件。');
  return readFileSync(file,'utf8').trim();
}

export function merchantPair(privateText, platformText) {
  function pem(s,kind) {
    if(s.includes('-----BEGIN'))return s;
    return '-----BEGIN ' + kind + '-----\n' + s.replace(/\s+/g,'') + '\n-----END ' + kind + '-----';
  }
  if (/PRIVATE KEY/.test(platformText)) throw Error('请提供支付平台的公钥，不能使用私钥。');
  const key = createPrivateKey(pem(privateText,'PRIVATE KEY'));
  const pub = createPublicKey(pem(platformText,'PUBLIC KEY'));
  for(const k of [key,pub]) {
    if(k.asymmetricKeyType !== 'rsa' || k.asymmetricKeyDetails.modulusLength < 2048)
      throw Error('请使用 RSA 2048 位或以上的商户应用私钥和支付平台公钥。');
  }
  if(createPublicKey(key).equals(pub))
    throw Error('验签需要支付平台的公钥，请勿填入商户自己的公钥。');
  return {
    privatePEM:key.export({type:'pkcs8',format:'pem'}),
    publicPEM:pub.export({type:'spki',format:'pem'})
  };
}
