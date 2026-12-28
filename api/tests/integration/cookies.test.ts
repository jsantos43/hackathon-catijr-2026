import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { app } from '../../src/app.js';
import { resetState } from '../helpers/factories.js';

/** O site precisa aceitar login em HTTP e em HTTPS, inclusive no mesmo navegador. */
const account = { name: 'Marina Teste', email: 'cookies@teste.dev', password: 'arremate123' };

const login = async (proto: 'http' | 'https') => {
  const res = await request(app)
    .post('/auth/login')
    .set('X-Forwarded-Proto', proto)
    .send({ email: account.email, password: account.password })
    .expect(200);
  return res.headers['set-cookie'] as unknown as string[];
};
const pair = (cookies: string[], name: string) => cookies.find((c) => c.startsWith(`${name}=`))!.split(';')[0]!;

describe('cookies de sessão', () => {
  beforeEach(async () => {
    await resetState();
    await request(app).post('/user').send(account).expect(201);
  });

  it('em HTTP não usa Secure e limita o refresh token a /auth', async () => {
    const cookies = await login('http');
    expect(cookies).toHaveLength(2);
    expect(String(cookies)).not.toMatch(/Secure/);
    expect(cookies.find((c) => c.startsWith('accessToken='))).toMatch(/Path=\/;/);
    expect(cookies.find((c) => c.startsWith('refreshToken='))).toMatch(/Path=\/auth;/);
    await request(app).get('/user').set('Cookie', pair(cookies, 'accessToken')).expect(200);
  });

  it('em HTTPS usa Secure com outro nome, para não impedir um login posterior em HTTP', async () => {
    const cookies = await login('https');
    for (const name of ['__Secure-accessToken', '__Secure-refreshToken']) {
      expect(cookies.find((c) => c.startsWith(`${name}=`))).toMatch(/; Secure/);
    }
    // Tem preferência sobre um cookie antigo criado em HTTP.
    await request(app)
      .get('/user')
      .set('Cookie', `accessToken=velho; ${pair(cookies, '__Secure-accessToken')}`)
      .expect(200);
    await request(app)
      .post('/auth/refresh')
      .set('X-Forwarded-Proto', 'https')
      .set('Cookie', pair(cookies, '__Secure-refreshToken'))
      .expect(200);
  });

  it('não envia HSTS, que obrigaria HTTPS no domínio inteiro', async () => {
    const res = await request(app).get('/').set('X-Forwarded-Proto', 'https');
    expect(res.headers).not.toHaveProperty('strict-transport-security');
  });
});
