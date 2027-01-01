import {build} from 'esbuild';
import {Miniflare,Response,convertV4MiniflareOptions} from 'miniflare';
import {fixtureBindings,transport} from './otp-fixture.mjs';

export async function localWorker({assets,onMessage,bindings={},port=0}) {
  const bundle=await build({entryPoints:['src/worker.js'],external:['cloudflare:workers'],format:'esm',platform:'browser',
    target:'es2022',bundle:true,write:false});
  const send=transport(onMessage);
  return new Miniflare(convertV4MiniflareOptions({
    cf:false,host:'127.0.0.1',port,durableObjectsPersist:false,workers:[{
      name:'folio-preview',modules:true,script:bundle.outputFiles[0].text,compatibilityDate:'2026-06-01',
      durableObjects:{LEDGER:{className:'FolioLedger',useSQLite:true}},
      serviceBindings:{ASSETS:assets},
      bindings:{SITE_ORIGIN:'https://folio.example.test',MONTH_CENTS:'990',YEAR_CENTS:'9900',MEMBER_NOTES:'enabled',
        ...fixtureBindings(),...bindings},
      outboundService:async req=>{
        const result=await send(req);
        return new Response(await result.text(),{status:result.status,headers:result.headers});
      }
    }]
  }));
}
