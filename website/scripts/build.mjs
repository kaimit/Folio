import {build} from 'esbuild';
import {createHash} from 'node:crypto';
import {existsSync,readFileSync,writeFileSync,mkdirSync,copyFileSync,readdirSync,unlinkSync} from 'node:fs';
const sha = data=>createHash('sha256').update(data).digest('hex');
const checksum = '859b17cf9ebb8289df11a8e4ad14d8793fa72e3b4ee5bf0744c61ce0fe23b33f';
let html = readFileSync('public/index.html', 'utf8');
let adminPage = readFileSync('public/admin.html','utf8');
if (!html.includes(checksum)) throw Error('Wrong release digest on the download page');
const releases={
  'Folio-macOS-arm64.zip':checksum,
  'Folio-1.2-guide.md': 'c12bde7e0a5c3e706641219c73e14fbe9b30d3fc166058d5ca6044e8c445b54c',
  'SHA256SUMS.txt': '55639e7cac56cff59021656def77d66fd7754e006240eccf8733ffe1bcfe1418'
};
for(const [name,hash] of Object.entries(releases)){
  const path='public/downloads/'+name;
  if(process.argv.includes('--release') && !existsSync(path))throw Error('Missing release file: '+path);
  if(existsSync(path) && sha(readFileSync(path))!==hash)throw Error('Expected original Folio v1.2 release file: '+name);
}
const bundle = entry => build({
  entryPoints: [entry], platform: 'browser', target: 'es2022',
  format: 'esm', write:false, minify: true, bundle: true, legalComments: 'inline'
}).then(result => result.outputFiles[0].contents);
const [account,admin] = await Promise.all([bundle('src/browser.js'),bundle('src/admin-browser.js')]);
const dest='.site';
for(const dir of ['assets','static','downloads','admin'])mkdirSync(dest+'/'+dir,{recursive:true});
const built=new Set();
for(const asset of ['reader.png','folio.png','crop.png','compress.png','coast.svg']){
  copyFileSync('public/assets/'+asset,dest+'/assets/'+asset);
}
const sources = {
  'account.js':account,
  'admin.js':admin,
  'admin.css':readFileSync('public/admin.css'),
  'site.css':Buffer.from(readFileSync('public/site.css','utf8').replaceAll('url(assets/','url(../assets/')),
  'site.js':readFileSync('public/site.js')
};
for(const [name,data] of Object.entries(sources)){
  const [stem,ext]=name.split('.');
  const hashed=stem+'-'+sha(data).slice(0,16)+'.'+ext;
  html=html.replace('"'+name+'"','"static/'+hashed+'"');
  adminPage=adminPage.replace('"'+name+'"','"/static/'+hashed+'"');
  built.add(hashed);
  writeFileSync(dest+'/static/'+hashed,data);
}
for(const file of readdirSync(dest+'/static')){
  if(/^(site|account|admin)-[a-f\d]{16}\.(js|css)$/.test(file) && !built.has(file)) unlinkSync(dest+'/static/'+file);
}
for(const name of Object.keys(releases)) {
  const path='public/downloads/'+name, output=dest+'/downloads/'+name;
  if(existsSync(path)) copyFileSync(path,output);
  else if(existsSync(output))unlinkSync(output);
}
copyFileSync('public/_headers',dest+'/_headers');
writeFileSync(dest+'/index.html',html);
writeFileSync(dest+'/admin/index.html',adminPage);
console.log('Built Folio site:',[...built].join(', '));
