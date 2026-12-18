export function handle(request, response) {
  if (request.method === 'GET' && request.url.split('?')[0] === '/health') {
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ status: 'ok' }));
    return;
  }
  response.writeHead(404);
  response.end();
}
