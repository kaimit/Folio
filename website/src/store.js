import {addTerm, day, downloadStart, check, text, random} from './utils.js';

const schema = [
  'CREATE TABLE IF NOT EXISTS accounts (id TEXT PRIMARY KEY, nickname TEXT NOT NULL, code_hash TEXT NOT NULL UNIQUE, joined INTEGER NOT NULL, paid_until INTEGER NOT NULL DEFAULT 0)',
  'CREATE TABLE IF NOT EXISTS credentials (id TEXT PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id), public_key TEXT NOT NULL, counter INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS keys_by_user ON credentials(uid)',
  'CREATE TABLE IF NOT EXISTS sessions (hash TEXT PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id), expires INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS session_expiry ON sessions(expires)',
  'CREATE INDEX IF NOT EXISTS session_owner ON sessions(uid)',
  'CREATE TABLE IF NOT EXISTS challenges (hash TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL, uid TEXT, nickname TEXT, expires INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS challenge_expiry ON challenges(expires)',
  'CREATE TABLE IF NOT EXISTS login_contacts (target TEXT PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, channel TEXT NOT NULL, hint TEXT NOT NULL, created INTEGER NOT NULL, UNIQUE(uid,channel))',
  'CREATE TABLE IF NOT EXISTS otp_challenges (target TEXT PRIMARY KEY, browser TEXT NOT NULL, binding TEXT NOT NULL, verifier TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, expires INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS otp_expiry ON otp_challenges(expires)',
  'CREATE TABLE IF NOT EXISTS otp_config (id INTEGER PRIMARY KEY CHECK(id = 1), fingerprint TEXT NOT NULL)',
  'CREATE TABLE IF NOT EXISTS throttle (key TEXT PRIMARY KEY, attempts INTEGER NOT NULL, expires INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS throttle_expiry ON throttle(expires)',
  'CREATE TABLE IF NOT EXISTS orders (id TEXT PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id), channel TEXT NOT NULL, term TEXT NOT NULL, cents INTEGER NOT NULL, created INTEGER NOT NULL, due INTEGER NOT NULL, paid INTEGER, transaction_id TEXT, paid_until INTEGER, UNIQUE(channel,transaction_id))',
  'CREATE INDEX IF NOT EXISTS order_owner ON orders(uid,created DESC)',
  'CREATE INDEX IF NOT EXISTS paid_by_account ON orders(uid,paid_until DESC) WHERE paid IS NOT NULL',
  'CREATE INDEX IF NOT EXISTS order_by_date ON orders(created DESC,id)',
  'CREATE INDEX IF NOT EXISTS paid_by_date ON orders(paid) WHERE paid IS NOT NULL',
  'CREATE INDEX IF NOT EXISTS expiry_by_account ON accounts(paid_until)',
  'CREATE INDEX IF NOT EXISTS registrations ON accounts(joined DESC,id)',
  'CREATE TABLE IF NOT EXISTS mac_downloads (id INTEGER PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, version TEXT NOT NULL, started INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS mac_download_owner ON mac_downloads(uid,started DESC,id DESC)',
  'CREATE INDEX IF NOT EXISTS mac_download_time ON mac_downloads(started DESC,id DESC)',
  'CREATE TABLE IF NOT EXISTS owner_sessions (hash TEXT PRIMARY KEY, owner TEXT NOT NULL, expires INTEGER NOT NULL, can_enrol_until INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS owner_tickets (nonce TEXT PRIMARY KEY, expires INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS owner_flows (hash TEXT PRIMARY KEY, owner TEXT NOT NULL, challenge TEXT NOT NULL, enrol_session TEXT, expires INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS owner_keys (owner TEXT PRIMARY KEY, id TEXT NOT NULL UNIQUE, public_key TEXT NOT NULL, counter INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, uid TEXT NOT NULL REFERENCES accounts(id), title TEXT NOT NULL, content TEXT NOT NULL, tag TEXT NOT NULL, modified INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS clip_owner ON clips(uid,modified DESC)'
];
export class Store {
  constructor(storage) {
    this.sql = storage.sql;
    this.atomic = fn => storage.transactionSync(fn);
    this.lastSweep = 0;
    for (const cmd of schema) this.sql.exec(cmd);
  }
  run(q,...args) { return this.sql.exec(q,...args); }
  many(q,...args) { return this.run(q,...args).toArray(); }
  one(q,...args) { return this.many(q,...args)[0]; }
  sweep(now) {
    if (now < this.lastSweep + 300000) return;
    for (const table of ['sessions','challenges','otp_challenges','throttle','owner_sessions','owner_tickets','owner_flows']) {
      this.run('DELETE FROM ' + table + ' WHERE expires <= ?',now);
    }
    this.run('DELETE FROM mac_downloads WHERE started<?',downloadStart(now));
    this.lastSweep = now;
  }
  limit(key, max, duration, now) {
    const row = this.one('SELECT attempts, expires FROM throttle WHERE key=?',key);
    if (!row || row.expires <= now) this.run('INSERT OR REPLACE INTO throttle VALUES(?,?,?)',key,1,now+duration);
    else {
      check(row.attempts < max,429,'操作频繁，请稍等片刻再试。');
      this.run('UPDATE throttle SET attempts=attempts+1 WHERE key=?',key);
    }
  }
  user(hash,now) {
    return hash && this.one('SELECT a.id,a.nickname,a.joined,a.paid_until FROM sessions s JOIN accounts a ON a.id=s.uid WHERE s.hash=? AND s.expires>?',hash,now);
  }
  permitMacDownload(hash,version,started,now) {
    this.sweep(now);
    const reader = this.user(hash,now);
    if (!reader) return false;
    if (started) this.run('INSERT INTO mac_downloads(uid,version,started) VALUES(?,?,?)',reader.id,version,now);
    return true;
  }
  profile(uid) {
    const account = this.one('SELECT nickname,joined,paid_until AS until FROM accounts WHERE id=?',uid);
    const orders = this.many('SELECT id,channel,term,cents,created,due,paid FROM orders WHERE uid=? AND (paid IS NOT NULL OR due>?) ORDER BY created DESC LIMIT 50',uid,Date.now());
    const contacts = Object.fromEntries(this.many('SELECT channel,hint FROM login_contacts WHERE uid=?',uid).map(c=>[c.channel,c.hint]));
    return {...account, orders, contacts, hasPasskey:!!this.one('SELECT 1 FROM credentials WHERE uid=? LIMIT 1',uid)};
  }
  session(uid,hash,now) {
    this.run('INSERT INTO sessions VALUES(?,?,?)',hash,uid,now + 30 * day);
    this.run('DELETE FROM sessions WHERE hash IN (SELECT hash FROM sessions WHERE uid=? ORDER BY expires DESC,rowid DESC LIMIT -1 OFFSET 12)',uid);
  }
  openOrder(uid,channel,term,cents,now) {
    const repeat = this.one('SELECT * FROM orders WHERE uid=? AND channel=? AND term=? AND cents=? AND due>? AND paid IS NULL ORDER BY created DESC LIMIT 1',uid,channel,term,cents,now + 35000);
    if (repeat) return repeat;
    const id = 'F' + crypto.randomUUID().replaceAll('-','').slice(0,30);
    this.run('INSERT INTO orders (id,uid,channel,term,cents,created,due) VALUES(?,?,?,?,?,?,?)',id,uid,channel,term,cents,now,now + 15*60000);
    return this.one('SELECT * FROM orders WHERE id=?',id);
  }
  settle({id,transaction,cents,channel},now) {
    return this.atomic(() => {
      const order = this.one('SELECT * FROM orders WHERE id=?',id);
      check(order && order.channel === channel && order.cents === cents && transaction && transaction.length < 128,400,'订单信息不匹配。');
      if (order.paid) {
        check(order.transaction_id === transaction,409);
        return order.paid_until;
      }
      check(!this.one('SELECT 1 FROM orders WHERE channel=? AND transaction_id=?',channel,transaction),409);
      const {paid_until} = this.one('SELECT paid_until FROM accounts WHERE id=?',order.uid);
      const until = addTerm(Math.max(now,paid_until),order.term);
      this.run('UPDATE orders SET paid=?,transaction_id=?,paid_until=? WHERE id=?',now,transaction,until,id);
      this.run('UPDATE accounts SET paid_until=? WHERE id=?',until,order.uid);
      return until;
    });
  }
  clips(uid) {
    return this.many('SELECT id,title,content,tag,modified FROM clips WHERE uid=? ORDER BY modified DESC',uid);
  }
  saveClip(uid, input, now) {
    const title = text(input.title,100,'标题',true), content = text(input.content,6000,'摘录',true), tag = text(input.tag || '',32,'分类');
    if (input.id) {
      const id = text(input.id,40,'摘录编号',true);
      const match = this.one('SELECT modified FROM clips WHERE id=? AND uid=?',id,uid);
      check(match,404,'找不到这条摘录。');
      check(match.modified === input.modified,409,'其他设备已修改这条摘录，请先刷新。');
      this.run('UPDATE clips SET title=?,content=?,tag=?,modified=? WHERE id=? AND uid=?',title,content,tag,Math.max(now,match.modified+1),id,uid);
      return id;
    }
    check(this.one('SELECT COUNT(*) AS n FROM clips WHERE uid=?',uid).n < 500,409,'最多可保存 500 条摘录。请先导出或整理。');
    const id = random(16);
    this.run('INSERT INTO clips VALUES(?,?,?,?,?,?)',id,uid,title,content,tag,now);
    return id;
  }
}
