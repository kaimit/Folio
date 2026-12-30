import {DatabaseSync} from 'node:sqlite';
import {Store} from '../src/store.js';
import {handleAPI} from '../src/api.js';

export const SITE_ORIGIN = 'https://foliopdfapp.com';
export const env = {SITE_ORIGIN, FOLIO_CHECKOUT:'off', MONTH_CENTS:'990', YEAR_CENTS:'9900', MEMBER_NOTES:'enabled'};
export const newStore = () => {
  const db = new DatabaseSync(':memory:');
  return new Store({
    sql:{exec(sql,...args) {
      const rows=db.prepare(sql).all(...args);
      return {toArray:()=>rows};
    }},
    transactionSync(fn) {
      db.exec('BEGIN');
      try {const result=fn();db.exec('COMMIT');return result;}
      catch(e){db.exec('ROLLBACK');throw e;}
    }
  });
};
export class Client {
  constructor(db,config=env) {this.db=db;this.config=config;this.cookies=new Map();}
  async send(path,body,headers={}) {
    const req=new Request(SITE_ORIGIN+'/api/'+path,{
      method:body===undefined?'GET':'POST',
      headers:{cookie:Array.from(this.cookies.entries()).map(([k,v])=>k+'='+v).join('; '),
        'X-Folio-Request':'1',Origin:SITE_ORIGIN,'Content-Type':'application/json',...headers},
      body:body===undefined?undefined:JSON.stringify(body)
    });
    const r=await handleAPI(this.db,req,this.config);
    const cookie=r.headers.get('set-cookie');
    if(cookie){const [key,v]=cookie.split(';')[0].split('=');this.cookies.set(key,v);}
    return {status:r.status,cookie,body:await r.json()};
  }
  register(name='阿青'){return this.send('auth/register-code',{name});}
}
