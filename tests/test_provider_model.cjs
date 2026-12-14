const assert = require('node:assert/strict');
const model = require('../ProviderModel.js');

assert.deepEqual(model.PROVIDERS, ['spotify', 'sonora']);

const spotify = { dbusName: 'org.mpris.MediaPlayer2.spotify', trackTitle: 'S' };
const sonora = { dbusName: 'org.mpris.MediaPlayer2.sonora', trackTitle: 'N' };
const browser = { dbusName: 'org.mpris.MediaPlayer2.brave.instance1', trackUrl: 'https://music.youtube.com/watch?v=1' };

assert.equal(model.compatiblePlayer('spotify', spotify), true);
assert.equal(model.compatiblePlayer('spotify', sonora), false);
assert.equal(model.compatiblePlayer('sonora', sonora), true);
assert.equal(model.compatiblePlayer('sonora', browser), false);
assert.equal(model.compatiblePlayer('youtube', browser), false);
assert.equal(model.compatiblePlayer('apple', browser), false);

assert.equal(model.validProvider('spotify'), 'spotify');
assert.equal(model.validProvider('sonora'), 'sonora');
assert.equal(model.validProvider('youtube'), 'spotify');
assert.equal(model.validProvider('apple'), 'spotify');

const cleaned = model.validBindings({
  spotify: 'org.mpris.MediaPlayer2.spotify',
  sonora: 'org.mpris.MediaPlayer2.sonora',
  apple: 'org.mpris.MediaPlayer2.chrome',
  youtube: 'org.mpris.MediaPlayer2.brave'
});
assert.deepEqual(cleaned, {
  spotify: 'org.mpris.MediaPlayer2.spotify',
  sonora: 'org.mpris.MediaPlayer2.sonora'
});

assert.equal(model.autoBoundPlayer([spotify, sonora], {}, 'sonora'), sonora);
assert.equal(model.autoBoundPlayer([browser], {}, 'sonora'), null);

assert.equal(model.safeArt('https://i.scdn.co/image/abc', '/home/u/.cache/sonora'), 'https://i.scdn.co/image/abc');
assert.equal(model.safeArt('file:///home/u/.cache/sonora/images/art.jpg', '/home/u/.cache/sonora'), 'file:///home/u/.cache/sonora/images/art.jpg');
assert.equal(model.safeArt('file:///home/u/.cache/sonora/../secret', '/home/u/.cache/sonora'), '');
assert.equal(model.safeArt('file:///etc/passwd', '/home/u/.cache/sonora'), '');
assert.equal(model.safeArt('javascript:alert(1)', '/home/u/.cache/sonora'), '');

console.log('ProviderModel tests passed (Spotify + Sonora, YT/Apple removed, safeArt validated).');
