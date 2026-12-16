import {createInterface} from 'node:readline';

const endpoint = new URL(process.argv[2]);
if (endpoint.hostname !== '127.0.0.1') throw Error('Only the disposable loopback target is supported');
const socket = new WebSocket(endpoint);
await new Promise((resolve, reject) => {
  socket.addEventListener('open', resolve, {once: true});
  socket.addEventListener('error', reject, {once: true});
});
let id = 0;
let reply;
socket.addEventListener('message', event => {
  const message = JSON.parse(event.data);
  if (message.id === id) reply(message);
});
console.log(JSON.stringify({ready: true}));
for await (const line of createInterface({input: process.stdin})) {
  const {type, client: [x,y], drag} = JSON.parse(line);
  const kinds = {1: 'mousePressed', 2: 'mouseReleased', 5: 'mouseMoved', 6: 'mouseMoved'};
  if (!kinds[type]) throw Error('Invalid mouse phase');
  if (drag && type === 5) {
    console.log(JSON.stringify({result: {}}));
    continue;
  }
  id++;
  const response = new Promise(resolve => { reply = resolve; });
  const mouse = {
    type: kinds[type], x, y, button: type === 5 ? 'none' : 'left',
    buttons: type === 1 || type === 6 ? 1 : 0, clickCount: type === 1 || type === 2 ? 1 : 0
  };
  const drop = {
    type: {1: 'dragEnter', 2: 'drop', 6: 'dragOver'}[type], x, y,
    data: {items: [{mimeType: 'text/plain', data: 'Parachute synthetic drag'}], dragOperationsMask: 1},
  };
  socket.send(JSON.stringify({id, method: drag ? 'Input.dispatchDragEvent' : 'Input.dispatchMouseEvent',
                              params: drag ? drop : mouse}));
  console.log(JSON.stringify(await response));
}
socket.close();
