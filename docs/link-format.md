# Link format

An ordinary HTTPS anchor must point to a Deezer track:

    https://www.deezer.com/track/<id>#deezer-chat-play=<payload>

The payload is unpadded base64url-encoded UTF-8 JSON with exactly two properties:

    {"artist":"Evanescence","title":"Bring Me To Life"}

Example generation in Node.js:

    const payload = Buffer.from(JSON.stringify({
      artist: 'Evanescence',
      title: 'Bring Me To Life'
    }), 'utf8').toString('base64url');
    console.log('https://www.deezer.com/track/80274512#deezer-chat-play=' + payload);

Only HTTPS Deezer track paths, optionally locale-prefixed, are accepted.
Payloads are limited to 2048 encoded characters, with each text field nonempty,
at most 300 UTF-16 code units, and free of ASCII control characters.

The extension forwards the validated payload to:

    deezer-chat-play://play/<payload>

The handler independently validates it and passes the decoded metadata as
data to a fixed local script. It does not evaluate arbitrary commands.
Numeric track ID is not included in the playback request. A valid link does not
guarantee track availability in your region.
