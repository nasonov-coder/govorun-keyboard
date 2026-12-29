# Govorun: a keyboard just for dictation

[Русская версия](README.ru.md) · [Privacy policy](PRIVACY.md)

An iPhone and iPad keyboard with no letters: a big dictation button and one row of keys you can set up yourself.
It records right in the keyboard, without a jump to another app.

<img src="docs/keyboard.png" width="300" alt="The Govorun keyboard: a dictation button above a row of keys">

Speech is recognized by an engine of your choice:

- **Apple**: the recognizer behind system dictation. No key, on the device.
- **A model on the device**: Parakeet (Ultra, TDT v3, Redux) or Nemotron Streaming Multilingual, downloaded in the app.
- **The cloud**: any service with an OpenAI-compatible API and your own key. OpenAI, OpenRouter and Groq are preset, and you can add as many servers of your own as you like.

Text appears in the field while you speak and is replaced by the final version when you stop. An optional
cleanup step lets a chat model fix punctuation and remove slips.

The interface is in English and Russian. Dictation languages are English and Russian.

## Build

You need Xcode 26 or later and an Apple developer account.

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and fill in your bundle id prefix and Team ID.
   Git ignores this file. The keyboard's id and the App Group derive from the prefix.
2. Open `Govorun.xcodeproj` and run the `Govorun` scheme. The first time, Xcode downloads FluidAudio.

New files in `App`, `Keyboard` and `Shared` join the project by themselves.

## Set up on the phone

1. Govorun → **Setup** → allow the microphone.
2. Settings → General → Keyboard → Keyboards → Add New Keyboard → Govorun, then turn on Allow Full Access.
   Without it iOS gives the keyboard no microphone and no network, so it only types digits and signs.
3. Download the language for Apple's engine on the same **Setup** screen, or pick another engine in **Recognition**.
4. For the cloud: add a key in **Providers**, choose the provider in **Recognition** and allow sending your voice to it.

### Your own server

**Providers → Add → Custom server** takes a base URL with the version, such as `https://example.com/v1`. The URL may
have parameters of its own (`?api-version=…`). The key can be sent as:

| Send key as | What the server gets |
| --- | --- |
| Authorization: Bearer | `Authorization: Bearer <key>` |
| Custom header | `<name>: <key>` |
| URL parameter | `?<name>=<key>` |
| No key | nothing |

Plain `http://` works only for servers on your local network.

## Sizes

**Developer → Keyboard sizes** takes JSON that replaces the standard sizes, in points. Write only what you want to change:

```json
{
  "all": { "cornerRadius": 14 },
  "folded": { "height": 50, "lineSpacing": 8 }
}
```

`all` applies to every position; a position's own values win over it.

| Position | When |
| --- | --- |
| `folded` | iPhone upright, folded iPhone Duo |
| `foldedSideways` | iPhone sideways |
| `upright` | unfolded iPhone Duo upright, narrow window on iPad |
| `laptop` | iPhone Duo half-folded like a laptop |
| `sideways` | unfolded iPhone Duo sideways, iPad |

| Size | Limits | Meaning |
| --- | --- | --- |
| `height` | 28–90 | height of a key and of the dictation button |
| `spacing`, `lineSpacing` | 0–16, 0–30 | gaps between keys and between rows |
| `side`, `top`, `bottom` | 0–30, 0–30, 0–40 | margins around the keys |
| `cornerRadius` | 0–45 | corners of the keys |
| `keyWidth` | 24–80 | width of a key in the one-line layout |
| `dictateWidth` | 60–200 | width of the dictation button in the one-line layout |
| `maxWidth` | 280–1400 | the keyboard does not grow wider than this |
| `letterSize`, `punctuationSize` | 10–48, 10–60 | font sizes |
| `globeReach` | 0–40 | how far to the left of the globe a tap still counts |

**Show All Sizes** fills in the current values. An error in the text is shown on the screen, and the keyboard keeps the standard sizes.

## How it works

```
Shared/     code shared by the app and the keyboard
  Settings.swift            settings as one JSON in the App Group
  KeyMetrics.swift          sizes of the keys and the JSON that overrides them
  SecretStore.swift         API keys in the keychain
  OpenAICompatible.swift    /audio/transcriptions, /chat/completions, /models
  LiveSession.swift         live recognition: Realtime API, Apple, models on the device
  LocalEngine.swift         downloads and runs models with FluidAudio
  DictationPipeline.swift   sound → text → cleanup
  HistoryStore.swift        recordings and texts, retry after a lost connection
Keyboard/   the keyboard extension (UIKit)
  WebAudioCapture.swift     records the microphone through a hidden WKWebView
  LiveTextWriter.swift      the draft in the text field
App/        the app with the settings (SwiftUI)
Packages/SpeechModels       FluidAudio with the parts Govorun does not need turned off
```

A short tap on the button starts dictation and the next one stops it; or hold it and let go. The sound goes straight
to a file, so a lost connection does not lose it: the keyboard and the app try again on their own.

## Known limits

- **Recording in a keyboard is not an official feature.** iOS gives keyboards no microphone API, so the sound comes
  from WebKit (`getUserMedia` in a hidden `WKWebView`). An iOS update may break this.
- **Memory.** iOS limits the memory of keyboards. If it closes Govorun during dictation with a model on the device,
  try Parakeet Redux, the lightest one.

## License

[MIT](LICENSE). The microphone recording is based on
[ios-keyboard-dictation](https://github.com/stephancill/ios-keyboard-dictation) by Stephan Cilliers (MIT). Models run on
[FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0). Full texts and the models' licenses are in
[App/Licenses.txt](App/Licenses.txt).
