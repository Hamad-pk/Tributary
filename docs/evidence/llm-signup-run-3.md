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

### generate with gemini-3.5-flash-lite
```
{
  "candidates": [
    {
      "content": {
        "parts": [
          {
            "text": "pong",
            "thoughtSignature": "EpYBCpMBAWkUfRPLf9FSbdZrBshqOnDA81EB9kSoFlRkUo0G4MGq2Tb3EB7m7/tuQ+MAbblgADAaC0QN2mm4C078i8ZY35yPib8ZwfItEIZr2b/DzaHM/znWl52nWYp2/NYYX4NJtA3fVXMx0SfJw2fKbJstlNS6l1JUb5RQ+WsXcU9fE8qSe92ZcnYGrWNRrWUD3rM1oykz"
          }
        ],
        "role": "model"
      },
      "finishReason": "STOP",
      "index": 0
    }
  ],
  "usageMetadata": {
    "promptTokenCount": 7,
    "candidatesTokenCount": 1,
    "totalTokenCount": 8,
    "promptTokensDetails": [
      {
        "modality": "TEXT",
        "tokenCount": 7
      }
    ],
    "serviceTier": "standard"
  },
  "modelVersion": "gemini-3.5-flash-lite",
  "responseId": "wh0Ia67HAeqCxN8P8YDrgQE"
}

HTTP 200
```

## OpenRouter
### list models (no key needed)
```
reachable; free-priced models (first 15): ['inclusionai/ling-3.2-flash:free', 'baidu/ernie-5.5-flash-preview:free', 'liquid/lfm-3-1.7b:free', 'particle-ai/particle-1:free', 'recursive/flint-v1.0:free', 'nvidia/nemotron-3.5-super-vl:free', 'nvidia/nemotron-3.5-lightning:free', 'nvidia/nemotron-3-ultra-550b-a55b:free', 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free', 'google/gemma-4-26b-a4b-it:free', 'google/gemma-4-31b-it:free', 'google/lyria-3-pro-preview', 'google/lyria-3-clip-preview', 'openrouter/free']
HTTP 200
```

### generate with google/gemma-4-31b-it:free
```
{"error":{"message":"Provider returned error","code":429,"metadata":{"raw":"google/gemma-4-31b-it:free is temporarily rate-limited upstream. Please retry shortly, or add your own provider key to use your own limits: https://openrouter.ai/workspaces/default/byok","provider_name":"Google AI Studio","is_byok":false,"provider_error_code":"429","limit_source":"upstream_provider_shared_pool","remedy_hint":"Retry shortly, add your own provider key to use your own limits (https://openrouter.ai/workspaces/default/byok), or route to another provider with provider routing: https://openrouter.ai/docs/feat
HTTP 429
```

