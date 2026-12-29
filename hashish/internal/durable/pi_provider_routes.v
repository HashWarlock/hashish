module durable

// Generated from the pinned Pi provider modules. See scripts/vroom-pi-providers-conformance.mjs.
// 1 accepts an assistant event stream. 2 accepts a classifier result.
fn pi_binding(provider string, api string) int {
	return match provider + '/' + api {
		'amazon-bedrock/bedrock-converse-stream' { 1 }
		'ant-ling/openai-completions' { 1 }
		'anthropic/anthropic-messages' { 1 }
		'google/google-generative-ai' { 1 }
		'google-ai-ultra/google-interactions' { 1 }
		'google-vertex/google-vertex' { 1 }
		'openai/openai-decisions' { 2 }
		'openai/openai-responses' { 1 }
		'azure/azure-openai-responses' { 1 }
		'azure/openai-completions' { 1 }
		'openai-codex/openai-codex-responses' { 1 }
		'radius/pi-decision' { 2 }
		'radius/pi-messages' { 1 }
		'typesafe/typesafe-system-one' { 2 }
		'nvidia/openai-completions' { 1 }
		'deepseek/openai-completions' { 1 }
		'github-copilot/anthropic-messages' { 1 }
		'github-copilot/openai-completions' { 1 }
		'github-copilot/openai-decisions' { 2 }
		'github-copilot/openai-responses' { 1 }
		'github-copilot/typesafe-system-one' { 2 }
		'xai/openai-responses' { 1 }
		'groq/openai-completions' { 1 }
		'cerebras/openai-completions' { 1 }
		'openrouter/anthropic-messages' { 1 }
		'openrouter/openai-completions' { 1 }
		'openrouter/typesafe-system-one' { 2 }
		'vercel-ai-gateway/anthropic-messages' { 1 }
		'vercel-ai-gateway/typesafe-system-one' { 2 }
		'zai/openai-completions' { 1 }
		'zai-coding-cn/openai-completions' { 1 }
		'mistral/mistral-conversations' { 1 }
		'minimax/anthropic-messages' { 1 }
		'minimax-cn/anthropic-messages' { 1 }
		'moonshotai/openai-completions' { 1 }
		'moonshotai-cn/openai-completions' { 1 }
		'huggingface/openai-completions' { 1 }
		'fireworks/anthropic-messages' { 1 }
		'fireworks/openai-completions' { 1 }
		'together/openai-completions' { 1 }
		'baseten/openai-completions' { 1 }
		'baseten/typesafe-system-one' { 2 }
		'opencode/anthropic-messages' { 1 }
		'opencode/google-generative-ai' { 1 }
		'opencode/openai-completions' { 1 }
		'opencode/openai-responses' { 1 }
		'opencode/typesafe-system-one' { 2 }
		'opencode-go/anthropic-messages' { 1 }
		'opencode-go/google-generative-ai' { 1 }
		'opencode-go/openai-completions' { 1 }
		'opencode-go/openai-responses' { 1 }
		'opencode-go/typesafe-system-one' { 2 }
		'kimi-coding/openai-completions' { 1 }
		'meta/openai-responses' { 1 }
		'cloudflare-workers-ai/cloudflare-workers-ai-system-one' { 2 }
		'cloudflare-workers-ai/openai-completions' { 1 }
		'cloudflare-ai-gateway/anthropic-messages' { 1 }
		'cloudflare-ai-gateway/openai-completions' { 1 }
		'cloudflare-ai-gateway/openai-responses' { 1 }
		'qwen-token-plan/openai-completions' { 1 }
		'qwen-token-plan-cn/openai-completions' { 1 }
		'qwen-token-plan-individual/openai-completions' { 1 }
		'qwen-token-plan-individual-cn/openai-completions' { 1 }
		'xiaomi/openai-completions' { 1 }
		'xiaomi-token-plan-cn/openai-completions' { 1 }
		'xiaomi-token-plan-ams/openai-completions' { 1 }
		'xiaomi-token-plan-sgp/openai-completions' { 1 }
		else { 0 }
	}
}
