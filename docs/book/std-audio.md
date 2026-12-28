# std.audio — Work with sound samples

A `Sound` stores a sample rate in frames per second, a channel count and interleaved signed 16-bit little-endian PCM bytes. A frame contains one sample from **each** channel. None of the in-memory examples needs an audio device.

## Allocate silence

```y,runnable
import std.audio;
let s = audio.create(8000, 2, 800)
println(s.frames())
println(s.seconds())
```

```output
800
0.100000
```

Eight hundred frames at 8000 per second last one tenth of a second. Stereo doubles the samples per frame, not the duration. For a single test frequency, `tone` builds a mono buffer and takes its duration in milliseconds rather than frames. If the bytes already have this layout, `from_pcm` wraps PCM rather than decoding a container file.

## Address one channel

```y,runnable
import std.audio;
let s = audio.create(8000, 2, 1)
s.set_sample(0, 1, 1200)
println(s.sample(0, 0))
println(s.sample(0, 1))
```

```output
0
1200
```

The left sample stays zero. The right sample becomes 1200. Indices begin at zero. Use the sample methods instead of manually computing the two-byte offsets in interleaved storage.

## Change the level

```y,runnable
import std.audio;
let s = audio.create(8000, 1, 1)
s.set_sample(0, 0, 1000)
let quieter = s.gain(0.5)
println(quieter.sample(0, 0))
```

```output
500
```

The amplitude is halved. Larger factors can exceed the available signed range. Check peaks before increasing gain. `to_mono` changes the channel layout and `resample` changes the rate. Neither is the same operation as scaling amplitude.

## Collapse stereo to mono

```y,runnable
import std.audio;
let stereo = audio.create(8000, 2, 1)
stereo.set_sample(0, 0, 100)
stereo.set_sample(0, 1, 300)
let mono = stereo.to_mono()
println(mono.sample(0, 0))
```

```output
200
```

The two channel values are averaged, giving 200. There is still one frame. Opposite signs can cancel even when both input channels have large samples.

## Change the sample rate

```y,runnable
import std.audio;
let original = audio.create(8000, 1, 80)
let converted = original.resample(16000)
println(converted.frames())
println(converted.seconds())
```

```output
160
0.010000
```

This doubles the number of frames, not the duration. The conversion uses linear interpolation. A rate change that does not correspond to a whole output frame count can round the length down. Changing a rate field alone would instead change the duration.

## Join successive buffers

```y,runnable
import std.audio;
let a = audio.create(8000, 1, 80)
let b = audio.create(8000, 1, 40)
println(a.concat(b).frames())
```

```output
120
```

This operation places the second sound **after** the first, not on top of it. The rate and number of channels must match. Otherwise `concat` returns the first sound unchanged. Convert or reject incompatible inputs first.

## Identify a container

```y,runnable
import std.audio;
let data = audio.create(8000, 1, 80).encode_wav()
println(audio.format(data))
```

```output
wav
```

`format` looks at the opening bytes. A WAV or FLAC signature is a clue about the format, not proof that the rest of the file is intact. The empty string means neither was recognized. A PCM buffer alone has no such container header. The decoder reads WAV and FLAC, but `save` writes WAV.

## Round-trip a WAV container

```y,runnable
import std.audio;
let s = audio.create(8000, 1, 80)
let data = s.encode_wav()
match audio.decode(data) {
    { value: decoded } => println(decoded.frames()),
    { error: e } => println(e.message)
}
```

```output
80
```

The decoded sound has 80 frames. The encoded bytes include a header, so their length is not the PCM length. Use `load` and `save` for local files. Inspect the optional I/O detail on errors.

## Check the output device

```y,native
import std.audio;
println(audio.available())
```

The answer depends on the host. For an existing sound, `play` returns `Result<void, audio.Error>`. For a long stream, `open_output` returns a stream or an error. Write PCM matching its declared rate and channels, check `drain` when queued audio must finish and close the stream on every return path.

## Finish a stream

This local listing sends a short buffer of silence to an output device. The book checks compile it without opening a device.

```y,check
import std.audio;
def send_silence() -> Result<void, audio.Error> {
    let stream = try audio.open_output(8000, 1)
    defer stream.close()
    let silence = audio.create(8000, 1, 80)
    try stream.write(silence.pcm)
    stream.drain()
}
if let { error: e } = send_silence() { eprintln(e.message) }
```

`write` takes PCM bytes, not the WAV header. A write can finish before the device consumes the last sample. `drain` waits for that point. The example keeps the first error and discards any error from the deferred close. If a close error matters, make it an explicit part of the result policy. Most applications need only a sound or an output stream.

## Recognize the service layer

On hosts using the PulseAudio protocol, `server_path` locates the service socket. An empty path is not a general test for the absence of all output devices. The lower-level `auth_packet`, `name_packet` and `create_packet` functions build service messages for authentication, naming a client and opening a stream. These messages are neither PCM nor WAV data. Let `open_output` manage that exchange.

## Find the stream in a complete program

In [the audio example](../../examples/play/tune.y), start at `open_output` and follow the lifetime of the stream. Identify the sample rate, channel count and buffer size separately. You can inspect these without playing any sound.
