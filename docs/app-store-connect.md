# Texts for App Store Connect

## TestFlight

**Beta app description**

Govorun is a keyboard just for dictation. Tap the button, speak, and the text appears in the field of any app.
Speech is recognized by Apple's engine on the device, by a model you download, or by a cloud service with your own key.

Говорун: клавиатура только для диктовки. Нажмите кнопку и говорите, текст появится в поле любого приложения.
Речь распознаёт движок Apple на устройстве, скачанная модель или облачный сервис по вашему ключу.

**What to test**

Open Govorun and follow Setup. Then try dictating in the apps you use every day: messengers, notes, mail.
Tell us where the text is wrong, late or missing.

**Privacy policy URL**: https://github.com/nasonov-coder/govorun-keyboard/blob/main/PRIVACY.md

**Sign-in required**: no

**Review notes**

Govorun is a keyboard extension with a companion app. No account or API key is needed to test it.

1. Open Govorun → Setup. Tap Allow microphone, then Download language.
2. Settings → General → Keyboard → Keyboards → Add New Keyboard → Govorun. Tap Govorun in the list and turn on Allow Full Access.
3. Open Govorun → Test, tap the text field, hold the globe key and choose Govorun.
4. Tap Dictate, speak, tap again. The text appears in the field.

With the default settings speech is recognized on the device by Apple's SpeechAnalyzer. Full Access is needed for the
microphone, the network and the settings shared with the app. Without it the keyboard still works: it types digits,
punctuation, space and return, and has a next-keyboard key.

The keyboard records audio through getUserMedia in a WKWebView, only after a tap on Dictate and while the system's
microphone indicator is on.

Cloud recognition is optional and off by default. It needs the user's own key and a separate permission that names the
server which receives the data (Recognition → Cloud → Permission). Cleanup asks for its own permission.

## App privacy

The developer receives no data. Optional cloud features send data to a service the user chooses, so declare:

| Data | Purpose | Linked to the user | Tracking |
| --- | --- | --- | --- |
| Audio Data | App Functionality | yes | no |
| Other User Content | App Functionality | yes | no |

## Export compliance

Only standard HTTPS encryption from the system; `ITSAppUsesNonExemptEncryption` is `false` in Info.plist.
