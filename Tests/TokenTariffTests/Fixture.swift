import Foundation

/// A small models.dev excerpt with real prices (models.dev, December 2026). The gpt-5.6 `flex`, `ultrafast`,
/// `Bad Name` and `broken` modes are made up to cover edge cases.
let fixtureJSON = #"""
{
  "openai": {
    "id": "openai",
    "name": "OpenAI",
    "models": {
      "gpt-4o": {
        "id": "gpt-4o", "name": "GPT-4o", "status": "deprecated",
        "cost": { "input": 2.5, "output": 10, "cache_read": 1.25 },
        "limit": { "context": 128000, "output": 16384 }
      },
      "gpt-5.6": {
        "id": "gpt-5.6", "name": "GPT-5.6",
        "cost": {
          "input": 5, "output": 30, "cache_read": 0.5, "cache_write": 6.25,
          "tiers": [ { "input": 10, "output": 45, "cache_read": 1, "cache_write": 12.5,
                       "tier": { "type": "context", "size": 272000 } } ],
          "context_over_200k": { "input": 10, "output": 45, "cache_read": 1, "cache_write": 12.5 }
        },
        "limit": { "context": 1050000, "input": 922000, "output": 128000 },
        "experimental": {
          "modes": {
            "fast": {
              "cost": { "input": 10, "output": 60, "cache_read": 1, "cache_write": 12.5 },
              "provider": { "body": { "service_tier": "priority" } }
            },
            "flex": {
              "cost": { "input": 2.5, "output": 15, "cache_read": 0.25, "cache_write": 3.125 },
              "provider": { "body": { "service_tier": "flex" } }
            },
            "pro": { "provider": { "body": { "reasoning": { "mode": "pro" } } } },
            "ultrafast": { "provider": { "body": { "additionalModelRequestFields": { "service_tier": "ultrafast" } } } },
            "Bad Name": { "cost": { "input": 1, "output": 1 } },
            "broken": { "cost": { "input": -1, "output": 1 } }
          }
        }
      },
      "free-thing": { "id": "free-thing", "limit": { "context": 1000 } }
    }
  },
  "anthropic": {
    "id": "anthropic",
    "models": {
      "claude-haiku-4-5": {
        "id": "claude-haiku-4-5", "name": "Claude Haiku 4.5 (latest)",
        "cost": { "input": 1, "output": 5, "cache_read": 0.1, "cache_write": 1.25 },
        "limit": { "context": 200000, "output": 64000 }
      }
    }
  },
  "google": {
    "id": "google",
    "models": {
      "gemini-2.5-flash-lite": {
        "id": "gemini-2.5-flash-lite", "name": "Gemini 2.5 Flash-Lite",
        "cost": { "input": 0.1, "output": 0.4, "cache_read": 0.01, "input_audio": 0.3 },
        "limit": { "context": 1048576, "output": 65536 }
      },
      "gemini-old-tiers": {
        "id": "gemini-old-tiers",
        "cost": { "input": 1.25, "output": 10, "context_over_200k": { "input": 2.5, "output": 15 } },
        "limit": { "context": 1048576, "output": 65536 }
      }
    }
  },
  "togetherai": {
    "id": "togetherai",
    "models": {
      "gpt-4o": { "id": "gpt-4o", "cost": { "input": 9, "output": 9 }, "limit": { "context": 128000 } }
    }
  },
  "vercel": {
    "id": "vercel",
    "models": {
      "anthropic/claude-haiku-4.5": {
        "id": "anthropic/claude-haiku-4.5",
        "cost": { "input": 1, "output": 5, "cache_read": 0.1, "cache_write": 1.25 },
        "limit": { "context": 200000, "output": 64000 }
      },
      "openai/gpt-realtime-2": {
        "id": "openai/gpt-realtime-2",
        "cost": { "input": 4, "output": 24, "cache_read": 0.4, "input_audio": 32, "output_audio": 64 },
        "limit": { "context": 128000, "output": 32000 }
      }
    }
  },
  "google-vertex-anthropic": {
    "id": "google-vertex-anthropic",
    "models": {
      "claude-haiku-4-5@20251001": {
        "id": "claude-haiku-4-5@20251001",
        "cost": { "input": 1.1, "output": 5.5 },
        "limit": { "context": 200000 }
      }
    }
  },
  "not-a-provider": "ignored"
}
"""#

let fixtureData = Data(fixtureJSON.utf8)
