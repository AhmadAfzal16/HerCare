# HerCare exercise narration

The session clips speak the English and Urdu lines in `assets/practice_voice.json`.

The English voice is Microsoft Zira Desktop, generated locally with Windows System.Speech. The Urdu cues use Meta's MMS Urdu VITS voice, the native Urdu-script model from Vineel Pratap, Andros Tjandra, Bowen Shi and colleagues at Meta AI. The Urdu model is available at no charge for noncommercial use. [Model](https://huggingface.co/facebook/mms-tts-urd-script_arabic) · [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/) · [Paper](https://arxiv.org/abs/2305.13516)

HerCare uses Codebucket Solutions' ONNX format conversion of the model with the Sherpa ONNX runtime. HerCare supplied its own Urdu script, trimmed quiet margins and encoded the clips as AAC. The app bundles the resulting clips for offline playback. [Pinned ONNX export and attribution](https://huggingface.co/codebucketsolutions/bolo-mms-tts-urdu/tree/713eced)

The generator is in the practice preview project at `hercare_practice_preview/tool/practice_speech.py`. Use the generation environment described there. English generation uses a Windows installation of Zira Desktop. Urdu generation uses Sherpa ONNX and the pinned Urdu model export. The main app and preview share the same source lines and rendered clips.

Run `python tool/practice_speech.py --verify` from the preview project to check its recordings against the source lines and verify the audio level and duration. Listening review by a native Urdu speaker is pending.
