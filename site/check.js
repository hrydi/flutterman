// Memeriksa apakah Flutterman berjalan di komputer ini. Hanya membaca sapaan
// pertama dari aplikasi; tidak meminta izin dan tidak mengirim data apa pun.
const button = document.getElementById('check');
const output = document.getElementById('running');
const say = output.dataset;

const greet = (port) => new Promise((resolve) => {
  let socket;
  const done = (value) => { clearTimeout(timer); socket?.close(); resolve(value); };
  // Longgar, karena browser bisa menanyakan izin akses jaringan lokal dulu.
  const timer = setTimeout(() => done(null), 30000);
  try { socket = new WebSocket(`ws://127.0.0.1:${port}`); } catch { return done(null); }
  socket.onerror = () => done(null);
  socket.onmessage = ({ data }) => {
    try { const hello = JSON.parse(data); done(hello.app === 'Flutterman' ? String(hello.version) : null); } catch { done(null); }
  };
});

button.hidden = false;
button.onclick = async () => {
  button.disabled = true;
  output.textContent = say.wait;
  let version = null;
  for (const port of [28181, 28282, 28383]) if ((version = await greet(port))) break;
  output.textContent = version ? say.yes.replace('{version}', version) : say.no;
  button.disabled = false;
};
