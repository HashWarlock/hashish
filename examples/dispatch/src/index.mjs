import { createServer } from 'node:http';
import { handle } from './handler.mjs';

const server = createServer(handle);
server.listen(Number(process.env.PORT ?? 3000), '127.0.0.1', () => {
  console.log('Listening on http://127.0.0.1:' + server.address().port);
});
