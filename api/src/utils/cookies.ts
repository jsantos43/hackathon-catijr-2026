import type { CookieOptions, Request, Response } from 'express';
import { env } from '../config/env.js';

/**
 * Cookies de sessão. O site funciona em HTTP e em HTTPS, na raiz de um domínio ou numa rota dele:
 *
 *  - `secure` depende do protocolo real da requisição (`req.secure`, que respeita o X-Forwarded-Proto),
 *    e não do NODE_ENV: em HTTP o navegador recusaria um cookie `secure`.
 *  - Em HTTPS o nome ganha o prefixo `__Secure-`. Com um nome só, quem entrou por HTTPS não
 *    conseguiria mais entrar por HTTP: o navegador não deixa uma página HTTP sobrescrever um cookie seguro.
 *  - O `path` é o caminho público da API, para não se misturar com outros sistemas do mesmo domínio.
 */
type Name = 'accessToken' | 'refreshToken';

const PATHS: Record<Name, string> = {
  accessToken: env.API_PUBLIC_PATH || '/',
  refreshToken: `${env.API_PUBLIC_PATH}/auth`,
};

const secureName = (name: Name) => `__Secure-${name}`;

const options = (name: Name, secure: boolean): CookieOptions => ({
  httpOnly: true,
  secure,
  sameSite: 'lax',
  path: PATHS[name],
});

/** Lê um cookie de sessão. O navegador só manda o `__Secure-` em HTTPS, e lá ele tem preferência. */
export const readAuthCookie = (cookies: Record<string, string | undefined> | undefined, name: Name) =>
  cookies?.[secureName(name)] ?? cookies?.[name];

export const setAuthCookies = (
  req: Request,
  res: Response,
  tokens: { accessToken: string; refreshToken: string },
) => {
  const set = (name: Name, value: string, ttlSeconds: number) => {
    // Um cookie criado em HTTP também é enviado em HTTPS: sai, para não sobrar uma sessão antiga.
    if (req.secure) res.clearCookie(name, options(name, false));
    res.cookie(req.secure ? secureName(name) : name, value, {
      ...options(name, req.secure),
      maxAge: ttlSeconds * 1000,
    });
  };

  set('accessToken', tokens.accessToken, env.accessTokenTtl);
  set('refreshToken', tokens.refreshToken, env.refreshTokenTtl);
};

export const clearAuthCookies = (req: Request, res: Response) => {
  for (const name of ['accessToken', 'refreshToken'] as const) {
    // Precisa do mesmo path usado ao criar, senão o navegador não remove o cookie.
    res.clearCookie(name, options(name, false));
    if (req.secure) res.clearCookie(secureName(name), options(name, true));
  }
};
