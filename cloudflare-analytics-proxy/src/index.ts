export interface Env {
  POSTHOG_BASE_URL: string;
  POSTHOG_APP_ID: string;
  POSTHOG_INGEST_API_KEY?: string;
}

const MAX_BODY_BYTES = 256 * 1024;

function corsHeaders(origin?: string | null): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': origin || '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, X-Project-Id',
    'Access-Control-Max-Age': '86400',
  };
}

function jsonResponse(
  data: unknown,
  status = 200,
  origin?: string | null,
): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...corsHeaders(origin),
    },
  });
}

async function forwardJsonPost(
  request: Request,
  env: Env,
  targetPath: string,
  origin?: string | null,
): Promise<Response> {
  const apiKey = (env.POSTHOG_INGEST_API_KEY || '').trim();
  if (!apiKey) {
    return jsonResponse(
      {
        ok: false,
        error:
          'POSTHOG_INGEST_API_KEY is not configured yet. Run scripts/provision_posthog.ps1 to create the project and bind its phk_ key.',
      },
      503,
      origin,
    );
  }

  const rawBody = await request.text();
  if (rawBody.length > MAX_BODY_BYTES) {
    return jsonResponse({ ok: false, error: 'Payload too large' }, 413, origin);
  }

  const baseUrl = env.POSTHOG_BASE_URL.replace(/\/+$/, '');
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    'X-API-Key': apiKey,
  };
  const projHeader = request.headers.get('X-Project-Id');
  if (projHeader) headers['X-Project-Id'] = projHeader;

  const upstream = await fetch(`${baseUrl}${targetPath}`, {
    method: 'POST',
    headers,
    body: rawBody,
  });

  const text = await upstream.text();
  return new Response(text, {
    status: upstream.status,
    headers: {
      'Content-Type':
        upstream.headers.get('Content-Type') || 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...corsHeaders(origin),
    },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const origin = request.headers.get('Origin');

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }

    if (request.method === 'GET' && url.pathname === '/health') {
      return jsonResponse(
        {
          ok: true,
          service: 'sin-box-ui-analytics',
          app_id: env.POSTHOG_APP_ID,
          configured: Boolean((env.POSTHOG_INGEST_API_KEY || '').trim()),
        },
        200,
        origin,
      );
    }

    if (request.method === 'GET' && url.pathname === '/api/surveys/active') {
      const baseUrl = env.POSTHOG_BASE_URL.replace(/\/+$/, '');
      const appId = url.searchParams.get('app_id') || env.POSTHOG_APP_ID;
      const upstream = await fetch(
        `${baseUrl}/api/surveys/active?app_id=${encodeURIComponent(appId)}`,
      );
      const text = await upstream.text();
      return new Response(text, {
        status: upstream.status,
        headers: {
          'Content-Type':
            upstream.headers.get('Content-Type') || 'application/json; charset=utf-8',
          'Cache-Control': 'no-store',
          ...corsHeaders(origin),
        },
      });
    }

    if (request.method === 'POST' && url.pathname === '/api/capture') {
      return forwardJsonPost(request, env, '/api/capture', origin);
    }

    if (request.method === 'POST' && url.pathname === '/api/replay/capture') {
      return forwardJsonPost(request, env, '/api/replay/capture', origin);
    }

    if (request.method === 'POST' && url.pathname === '/api/surveys/responses') {
      return forwardJsonPost(request, env, '/api/surveys/responses', origin);
    }

    return jsonResponse({ ok: false, error: 'Not found' }, 404, origin);
  },
};
