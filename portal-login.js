'use strict';

// Implements the account login flow served by the local BNU SRun portal.
// Credentials arrive only on stdin from the current user's DPAPI-protected store.
const http = require('node:http');
const crypto = require('node:crypto');

const origin = 'http://172.16.202.202';
const alphabet = 'LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA';
const standardAlphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function get(path) {
  return new Promise((resolve, reject) => {
    const request = http.get(origin + path, { timeout: 8000 }, (response) => {
      let body = '';
      response.setEncoding('utf8');
      response.on('data', (chunk) => {
        body += chunk;
        if (body.length > 250000) request.destroy(new Error('response_too_large'));
      });
      response.on('end', () => {
        if (response.statusCode !== 200) return reject(new Error('http_status'));
        resolve(body);
      });
    });
    request.on('timeout', () => request.destroy(new Error('timeout')));
    request.on('error', reject);
  });
}

function query(path, params) {
  const callback = 'bnu_auto_' + crypto.randomBytes(8).toString('hex');
  const url = new URL(path, origin);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));
  url.searchParams.set('callback', callback);
  url.searchParams.set('_', String(Date.now()));
  return get(url.pathname + url.search).then((body) => {
    const trimmed = body.trim();
    if (trimmed.startsWith('{')) return JSON.parse(trimmed);
    const start = callback + '(';
    if (!trimmed.startsWith(start) || !/^\)\s*;?$/.test(trimmed.slice(trimmed.lastIndexOf(')')))) {
      throw new Error('invalid_jsonp');
    }
    return JSON.parse(trimmed.slice(start.length, trimmed.lastIndexOf(')')));
  });
}

function pageConfig(html) {
  const acid = /\bacid\s*:\s*["'](\d+)["']/.exec(html)?.[1];
  const ip = /\bip\s*:\s*["']([0-9.]+)["']/.exec(html)?.[1];
  const doubleStack = /"DoubleStackPC"\s*:\s*true/.test(html);
  const authIp = /"AuthIP"\s*:\s*"([^"]*)"/.exec(html)?.[1] || '';
  if (!acid || !ip || !/^\d{1,3}(?:\.\d{1,3}){3}$/.test(ip) || doubleStack || authIp) {
    throw new Error('unsupported_portal_config');
  }
  return { acid, ip };
}

// Matches the xencode and custom base64 functions shipped in Portal.js.
function encodeInfo(info, token) {
  const input = JSON.stringify(info);
  const toWords = (str, includeLength) => {
    const words = [];
    for (let index = 0; index < str.length; index += 4) {
      words[index >> 2] = str.charCodeAt(index) |
        str.charCodeAt(index + 1) << 8 |
        str.charCodeAt(index + 2) << 16 |
        str.charCodeAt(index + 3) << 24;
    }
    if (includeLength) words.push(str.length);
    return words;
  };
  const values = toWords(input, true);
  const key = toWords(token, false);
  while (key.length < 4) key.push(0);
  const last = values.length - 1;
  let z = values[last];
  let y = values[0];
  const delta = 0x86014019 | 0x183639A0;
  let sum = 0;
  let rounds = Math.floor(6 + 52 / (last + 1));
  while (rounds-- > 0) {
    sum = (sum + delta) & (0x8CE0D9BF | 0x731F2640);
    const e = sum >>> 2 & 3;
    let p;
    for (p = 0; p < last; p++) {
      y = values[p + 1];
      let m = z >>> 5 ^ y << 2;
      m += y >>> 3 ^ z << 4 ^ (sum ^ y);
      m += key[p & 3 ^ e] ^ z;
      z = values[p] = (values[p] + m) & (0xEFB8D130 | 0x10472ECF);
    }
    y = values[0];
    let m = z >>> 5 ^ y << 2;
    m += y >>> 3 ^ z << 4 ^ (sum ^ y);
    m += key[p & 3 ^ e] ^ z;
    z = values[last] = (values[last] + m) & (0xBB390742 | 0x44C6F8BD);
  }
  const bytes = [];
  for (const word of values) {
    bytes.push(word & 255, word >>> 8 & 255, word >>> 16 & 255, word >>> 24 & 255);
  }
  const base64 = Buffer.from(bytes).toString('base64').replace(/[A-Za-z0-9+/]/g, (char) => {
    return alphabet[standardAlphabet.indexOf(char)];
  });
  return '{SRBX1}' + base64;
}

function safeCode(value) {
  return String(value || 'unknown').replace(/[^A-Za-z0-9_.-]/g, '').slice(0, 80) || 'unknown';
}

async function run(credentials, probeOnly, switchMode) {
  const html = await get('/srun_portal_pc?ac_id=39&theme=bnu');
  const { acid, ip } = pageConfig(html);
  const info = await query('/cgi-bin/rad_user_info', { ip });
  let currentUsername = String(info.username || info.user_name || '');
  if (info.error === 'ok' && info.online_ip) {
    if (!switchMode || currentUsername.toLowerCase() === String(credentials?.username || '').trim().toLowerCase()) {
      return {
        status: 'already_online',
        username: currentUsername,
        stats: {
          username: currentUsername,
          sum_bytes: info.sum_bytes ?? info.user_bytes ?? '',
          sum_seconds: info.sum_seconds ?? info.user_seconds ?? '',
          user_balance: info.user_balance ?? info.balance ?? '',
          online_ip: info.online_ip || info.user_ip || ip,
          product_name: info.product_name || info.user_product || info.user_group_name ||
            info.user_info || info.user_title || info.user_group || info.user_access || ''
        }
      };
    }
    if (!currentUsername) return { status: 'logout_current_unknown' };
    const logout = await query('/cgi-bin/srun_portal', {
      action: 'logout', username: currentUsername, ac_id: acid, ip, double_stack: 0
    });
    if (logout.error !== 'ok') {
      return { status: 'logout_failed', code: safeCode(logout.ecode || logout.error) };
    }
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const afterLogout = await query('/cgi-bin/rad_user_info', { ip });
    if (afterLogout.error === 'ok' && afterLogout.online_ip) {
      return { status: 'logout_unconfirmed', username: String(afterLogout.username || afterLogout.user_name || currentUsername) };
    }
  }
  if (probeOnly) return { status: 'offline_probe_ready' };
  if (!credentials || !credentials.username || !credentials.password) {
    return { status: 'credentials_missing' };
  }

  const username = credentials.username.trim();
  const password = credentials.password;
  if (!username || !password) return { status: 'credentials_missing' };
  const challenge = await query('/cgi-bin/get_challenge', { username, ip });
  if (challenge.error !== 'ok' || !challenge.challenge) {
    return { status: 'challenge_failed', code: safeCode(challenge.error || challenge.ecode) };
  }
  const token = challenge.challenge;
  const hmd5 = crypto.createHmac('md5', token).update(password, 'utf8').digest('hex');
  const encoded = encodeInfo({ username, password, ip, acid, enc_ver: 'srun_bx1' }, token);
  const checksumInput = token + username + token + hmd5 + token + acid +
    token + ip + token + '200' + token + '1' + token + encoded;
  const chksum = crypto.createHash('sha1').update(checksumInput, 'utf8').digest('hex');
  const response = await query('/cgi-bin/srun_portal', {
    action: 'login', username, password: '{MD5}' + hmd5,
    os: 'Windows 10', name: 'Windows', double_stack: 0,
    chksum, info: encoded, ac_id: acid, ip, n: 200, type: 1
  });
  if (response.error_msg === 'ip_already_online_error') {
    return { status: 'already_online' };
  }
  if (response.error !== 'ok') {
    return { status: 'auth_failed', code: safeCode(response.ecode || response.error) };
  }
  for (let attempt = 0; attempt < 3; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const online = await query('/cgi-bin/rad_user_info', { ip });
    if (online.error === 'ok' && online.online_ip) return { status: 'authenticated' };
  }
  return { status: 'verification_pending' };
}

async function main() {
  const probeOnly = process.argv.includes('--probe');
  const switchMode = process.argv.includes('--switch');
  let input = '';
  if (!probeOnly) {
    for await (const chunk of process.stdin) {
      input += chunk;
      if (input.length > 16000) throw new Error('input_too_large');
    }
  }
  const credentials = probeOnly ? null : JSON.parse(input);
  return run(credentials, probeOnly, switchMode);
}

if (require.main === module) {
  main().then((result) => {
    process.stdout.write(JSON.stringify(result) + '\n');
  }).catch((error) => {
    const allowed = new Set(['unsupported_portal_config', 'invalid_jsonp', 'response_too_large', 'timeout', 'http_status', 'input_too_large']);
    process.stdout.write(JSON.stringify({
      status: 'error',
      code: allowed.has(error.message) ? error.message : 'request_or_parse_failed'
    }) + '\n');
    process.exitCode = 1;
  });
}

module.exports = { encodeInfo };
