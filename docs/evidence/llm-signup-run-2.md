## Google AI Studio
### list models (shows what you may use; pick one for GOOGLE_MODEL)
```
      "name": "models/gemini-2.5-flash",
      "name": "models/gemini-2.5-pro",
      "name": "models/gemini-2.5-flash-preview-tts",
      "name": "models/gemini-2.5-pro-preview-tts",
      "name": "models/gemma-4-26b-a4b-it",
      "name": "models/gemma-4-31b-it",
      "name": "models/gemini-flash-latest",
      "name": "models/gemini-flash-lite-latest",
      "name": "models/gemini-pro-latest",
      "name": "models/gemini-2.5-flash-lite",
      "name": "models/gemini-2.5-flash-image",
      "name": "models/gemini-3-flash-preview",
      "name": "models/gemini-3.1-pro-preview",
      "name": "models/gemini-3.1-pro-preview-customtools",
      "name": "models/gemini-3.1-flash-lite-preview",
      "name": "models/gemini-3.1-flash-lite",
      "name": "models/gemini-3-pro-image-preview",
      "name": "models/gemini-3-pro-image",
      "name": "models/nano-banana-pro-preview",
      "name": "models/gemini-3.1-flash-image-preview",
```

### generate with gemini-2.5-flash-lite
```
{
  "error": {
    "code": 404,
    "message": "This model models/gemini-2.5-flash-lite is no longer available to new users. Please update your code to use models/gemini-3.5-flash-lite for the latest features and improvements. We recommend you to use the Interactions API (https://aistudio.google.com/docs/get-started).",
    "status": "NOT_FOUND"
  }
}

HTTP 404
```

## OpenRouter
### list models (no key needed)
```
reachable; free-priced models (first 15): ['inclusionai/ling-3.2-flash:free', 'baidu/ernie-5.5-flash-preview:free', 'liquid/lfm-3-1.7b:free', 'particle-ai/particle-1:free', 'recursive/flint-v1.0:free', 'nvidia/nemotron-3.5-super-vl:free', 'nvidia/nemotron-3.5-lightning:free', 'nvidia/nemotron-3-ultra-550b-a55b:free', 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free', 'google/gemma-4-26b-a4b-it:free', 'google/gemma-4-31b-it:free', 'google/lyria-3-pro-preview', 'google/lyria-3-clip-preview', 'openrouter/free']
HTTP 200
```

### generate with google/gemma-4-31b-it:free
```

         
{"id":"gen-1795692542-i6FbBhyuTREgaGErG6Fc","object":"chat.completion","created":1795692542,"model":"google/gemma-4-31b-it:free","provider":"Google AI Studio","system_fingerprint":null,"service_tier":"default","choices":[{"index":0,"logprobs":null,"finish_reason":"stop","native_finish_reason":"STOP","message":{"role":"assistant","content":"pong","refusal":null,"reasoning":null}}],"usage":{"prompt_tokens":8,"completion_tokens":1,"total_tokens":9,"cost":0,"is_byok":false,"prompt_tokens_details":{"cached_tokens":0,"cache_write_tokens":0,"audio_tokens":0,"video_tokens":0},"cost_details":{"upstream
HTTP 200
```

