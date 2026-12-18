import Foundation
import AppKit
import Darwin

// MARK: - Service Category & Profile Models

enum ServiceBlockCategory: String, CaseIterable, Identifiable, Codable {
    case ai = "ai"
    case aiAgents = "ai_agents"
    case gaming = "gaming"

    var id: String { rawValue }

    func title(l10n: L10n) -> String {
        switch self {
        case .ai: return l10n.t("سرویس‌های هوش مصنوعی", "AI Services")
        case .aiAgents: return l10n.t("ایجنت‌های هوش مصنوعی", "AI Agents")
        case .gaming: return l10n.t("شرکت‌های بازی‌سازی", "Gaming Companies")
        }
    }

    var icon: String {
        switch self {
        case .ai: return "cpu.fill"
        case .aiAgents: return "brain"
        case .gaming: return "gamecontroller.fill"
        }
    }
}

struct ServiceBlockProfile: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitleFA: String
    let subtitleEN: String
    let category: ServiceBlockCategory
    let icon: String
    let domains: [String]
    let cidrRanges: [String]
    let sharedCIDRWarningFA: String?
    let sharedCIDRWarningEN: String?
    let usesSharedCDN: Bool
    let officialFeedURLs: [String]
}

// MARK: - Curated AI & Gaming Block Catalog

enum ServiceBlockCatalog {
    static let googleAIProfileID = "google_ai"

    static let allProfiles: [ServiceBlockProfile] = aiProfiles + aiAgentProfiles + gamingProfiles

    static let aiProfiles: [ServiceBlockProfile] = [
        ServiceBlockProfile(
            id: googleAIProfileID,
            name: "Google AI (Gemini & Vertex)",
            subtitleFA: "جمنای، AI Studio، Vertex AI، NotebookLM، DeepMind و Labs",
            subtitleEN: "Gemini, AI Studio, Vertex AI, NotebookLM, DeepMind & Labs",
            category: .ai,
            icon: "sparkles",
            domains: [
                "gemini.google.com",
                "aistudio.google.com",
                "generativelanguage.googleapis.com",
                "aiplatform.googleapis.com",
                "bard.google.com",
                "notebooklm.google.com",
                "deepmind.google",
                "deepmind.com",
                "labs.google",
                "labs.google.com",
                "jules.google.com",
                "aisandbox-pa.googleapis.com",
                "alkalimakersuite-pa.clients6.google.com",
                "geller-pa.googleapis.com",
                "opal.withgoogle.com",
                "antigravity.google"
            ],
            cidrRanges: [
                "142.250.0.0/15",
                "172.217.0.0/16",
                "172.253.0.0/16",
                "216.58.192.0/19",
                "74.125.0.0/16",
                "64.233.160.0/19",
                "209.85.128.0/17",
                "216.239.32.0/19",
                "108.177.0.0/17",
                "2607:f8b0::/32",
                "2a00:1450::/32"
            ],
            sharedCIDRWarningFA: "رنج IP گوگل با Gmail، YouTube و سرچ مشترک است. به‌صورت پیش‌فرض فقط دامنه‌های AI گوگل مسدود می‌شوند؛ فقط در صورت نیاز به بلاک کل گوگل گزینه رنج IP گوگل را فعال کنید.",
            sharedCIDRWarningEN: "Google's IP ranges are shared with Gmail, YouTube & Search. Domain blocking blocks only Google AI; enable Google Shared CIDRs only if you want to block all of Google.",
            usesSharedCDN: false,
            officialFeedURLs: ["https://www.gstatic.com/ipranges/goog.json"]
        ),
        ServiceBlockProfile(
            id: "anthropic_claude",
            name: "Anthropic (Claude)",
            subtitleFA: "سایت Claude، API کلاد، Console و رنج‌های IP رسمی",
            subtitleEN: "Claude.ai, Claude API, Console & Official CIDR Ranges",
            category: .ai,
            icon: "brain.head.profile",
            domains: [
                "claude.ai",
                "claude.com",
                "anthropic.com",
                "api.anthropic.com",
                "console.anthropic.com",
                "platform.claude.com",
                "docs.anthropic.com",
                "statsig.anthropic.com"
            ],
            cidrRanges: [
                "160.79.104.0/21",
                "153.61.208.0/20",
                "2607:6bc0::/48"
            ],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS399358"]
        ),
        ServiceBlockProfile(
            id: "openai_chatgpt",
            name: "OpenAI (ChatGPT & Sora)",
            subtitleFA: "چت‌جی‌پی‌تی، API اپن‌ای‌آی، Platform، Sora و Realtime",
            subtitleEN: "ChatGPT, OpenAI API, Platform, Sora & Realtime",
            category: .ai,
            icon: "bubble.left.and.text.bubble.right.fill",
            domains: [
                "openai.com",
                "chatgpt.com",
                "chat.openai.com",
                "api.openai.com",
                "platform.openai.com",
                "auth.openai.com",
                "auth0.openai.com",
                "cdn.openai.com",
                "oaistatic.com",
                "cdn.oaistatic.com",
                "oaiusercontent.com",
                "sora.com",
                "sora.chatgpt.com",
                "ab.chatgpt.com",
                "ws.chatgpt.com",
                "realtime.chatgpt.com",
                "operator.chatgpt.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: [
                "https://openai.com/chatgpt-connectors.json",
                "https://openai.com/gptbot.json",
                "https://openai.com/chatgpt-user.json",
                "https://openai.com/searchbot.json"
            ]
        ),
        ServiceBlockProfile(
            id: "xai_grok",
            name: "xAI (Grok)",
            subtitleFA: "وبسایت Grok، API و کنسول x.ai",
            subtitleEN: "Grok web, x.ai API & Console",
            category: .ai,
            icon: "bolt.circle.fill",
            domains: ["x.ai", "grok.com", "api.x.ai", "console.x.ai", "accounts.x.ai", "ide.x.ai"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "deepseek",
            name: "DeepSeek",
            subtitleFA: "چت DeepSeek، API و پلتفرم",
            subtitleEN: "DeepSeek Chat, API & Platform",
            category: .ai,
            icon: "waveform.path.ecg",
            domains: ["deepseek.com", "chat.deepseek.com", "api.deepseek.com", "platform.deepseek.com", "cdn.deepseek.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "perplexity",
            name: "Perplexity AI",
            subtitleFA: "سرچ Perplexity، API سونار و Labs",
            subtitleEN: "Perplexity Search, Sonar API & Labs",
            category: .ai,
            icon: "magnifyingglass.circle.fill",
            domains: ["perplexity.ai", "api.perplexity.ai", "labs.perplexity.ai", "pplx.ai", "sonar.perplexity.ai"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: [
                "https://www.perplexity.ai/perplexitybot.json",
                "https://www.perplexity.ai/perplexity-user.json"
            ]
        ),
        ServiceBlockProfile(
            id: "mistral",
            name: "Mistral AI",
            subtitleFA: "Le Chat، API میسترال و Codestral",
            subtitleEN: "Le Chat, Mistral API & Codestral",
            category: .ai,
            icon: "wind",
            domains: ["mistral.ai", "chat.mistral.ai", "api.mistral.ai", "console.mistral.ai", "codestral.mistral.ai", "la-plateforme.mistral.ai"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: ["https://mistral.ai/mistralai-user-ips.json"]
        ),
        ServiceBlockProfile(
            id: "microsoft_github_copilot",
            name: "Microsoft & GitHub Copilot",
            subtitleFA: "کوپایلت مایکروسافت و گیت‌هاب",
            subtitleEN: "Microsoft Copilot & GitHub Copilot API",
            category: .ai,
            icon: "chevron.left.forwardslash.chevron.right",
            domains: [
                "copilot.microsoft.com",
                "copilot.cloud.microsoft",
                "sydney.bing.com",
                "copilot.github.com",
                "api.githubcopilot.com",
                "api.individual.githubcopilot.com",
                "api.business.githubcopilot.com",
                "api.enterprise.githubcopilot.com",
                "copilot-proxy.githubusercontent.com",
                "copilot-telemetry.githubusercontent.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: ["https://api.github.com/meta"]
        ),
        ServiceBlockProfile(
            id: "meta_ai",
            name: "Meta AI",
            subtitleFA: "متا ای‌آی و پورتال Llama",
            subtitleEN: "Meta.ai & Llama Portal",
            category: .ai,
            icon: "infinity.circle.fill",
            domains: ["meta.ai", "ai.meta.com", "llama.meta.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_coding_tools",
            name: "AI Coding IDEs",
            subtitleFA: "Cursor، Windsurf / Codeium، Tabnine و Augment",
            subtitleEN: "Cursor, Windsurf / Codeium, Tabnine & Augment",
            category: .ai,
            icon: "hammer.fill",
            domains: [
                "cursor.com", "cursor.sh", "api2.cursor.sh", "api3.cursor.sh", "repo42.cursor.sh",
                "codeium.com", "windsurf.com", "api.codeium.com", "server.codeium.com",
                "tabnine.com", "api.tabnine.com", "augmentcode.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_gateways_inference",
            name: "AI Gateways & Inference",
            subtitleFA: "OpenRouter، Groq، Hugging Face، Cohere، Together، Fireworks، Replicate",
            subtitleEN: "OpenRouter, Groq, Hugging Face, Cohere, Together, Fireworks, Replicate",
            category: .ai,
            icon: "network",
            domains: [
                "openrouter.ai", "api.openrouter.ai",
                "groq.com", "api.groq.com", "console.groq.com",
                "huggingface.co", "hf.co", "api-inference.huggingface.co", "router.huggingface.co",
                "cohere.com", "cohere.ai", "api.cohere.com", "api.cohere.ai",
                "together.ai", "api.together.xyz",
                "fireworks.ai", "api.fireworks.ai",
                "replicate.com", "api.replicate.com",
                "cerebras.ai", "api.cerebras.ai"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "creative_consumer_ai",
            name: "Creative & Consumer AI",
            subtitleFA: "Poe، Character.AI، Midjourney، Runway، ElevenLabs، Suno",
            subtitleEN: "Poe, Character.AI, Midjourney, Runway, ElevenLabs, Suno",
            category: .ai,
            icon: "paintbrush.pointed.fill",
            domains: [
                "poe.com", "character.ai", "beta.character.ai",
                "midjourney.com", "api.midjourney.com",
                "runwayml.com", "app.runwayml.com",
                "elevenlabs.io", "api.elevenlabs.io",
                "suno.com", "suno.ai", "leonardo.ai", "klingai.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        )
    ]

    static let aiAgentProfiles: [ServiceBlockProfile] = [
        ServiceBlockProfile(
            id: "ai_agents_autonomous",
            name: "Autonomous AI Agents (Devin, Manus, OpenHands)",
            subtitleFA: "ایجنت‌های خودمختار Devin (Cognition)، Manus AI، OpenHands، Factory و Dust",
            subtitleEN: "Devin (Cognition), Manus AI, OpenHands, Factory AI, Dust & Relevance AI",
            category: .aiAgents,
            icon: "brain",
            domains: [
                "devin.ai", "app.devin.ai", "api.devin.ai", "cognition.ai",
                "manus.im", "manus.ai", "app.manus.im", "api.manus.im",
                "all-hands.dev", "app.all-hands.dev", "openhands.dev",
                "factory.ai", "app.factory.ai", "api.factory.ai",
                "dust.tt", "app.dust.tt",
                "relevanceai.com", "api.relevanceai.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_agents_coding_cli",
            name: "AI Coding Agents & CLIs (Claude Code, Codex, Cline)",
            subtitleFA: "کلاد کد، OpenAI Codex، Cline، Roo Code، Aider، Amp، Kiro، Zed AI و Jules",
            subtitleEN: "Claude Code, OpenAI Codex, Cline, Roo Code, Aider, Amp, Kiro, Zed AI & Jules",
            category: .aiAgents,
            icon: "terminal.fill",
            domains: [
                "code.claude.com", "mcp.anthropic.com",
                "codex.openai.com",
                "cline.bot", "api.cline.bot",
                "roocode.com",
                "ampcode.com", "sourcegraph.com", "api.sourcegraph.com",
                "kilocode.ai", "opencode.ai", "aider.chat",
                "kiro.dev",
                "zed.dev", "cloud.zed.dev",
                "continue.dev", "api.continue.dev",
                "jules.google.com", "antigravity.google", "idx.google.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_agents_app_builders",
            name: "AI App & Web Agents (Replit, v0, Bolt, Lovable)",
            subtitleFA: "ایجنت‌های ساخت اپلیکیشن Replit Agent، Vercel v0، Bolt.new، Lovable و Firebase Studio",
            subtitleEN: "Replit Agent, Vercel v0, Bolt.new, Lovable & Firebase Studio",
            category: .aiAgents,
            icon: "hammer.circle.fill",
            domains: [
                "replit.com", "replit.dev", "agent.replit.com",
                "v0.dev", "v0.app", "api.v0.dev",
                "bolt.new", "stackblitz.com",
                "lovable.dev", "api.lovable.dev",
                "studio.firebase.google.com",
                "emergent.sh", "same.new"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_agents_cloud_tooling",
            name: "AI Agent Cloud & Tooling (LangSmith, CrewAI, E2B)",
            subtitleFA: "زیرساخت ایجنت‌ها: LangSmith، CrewAI، Dify، Composio، E2B، Browser-Use، Firecrawl، Tavily",
            subtitleEN: "LangSmith, CrewAI, Dify, Composio, E2B Sandboxes, Browser-Use, Firecrawl & Tavily",
            category: .aiAgents,
            icon: "point.3.connected.trianglepath.dotted",
            domains: [
                "langchain.com", "smith.langchain.com", "api.smith.langchain.com",
                "crewai.com", "app.crewai.com",
                "dify.ai", "cloud.dify.ai",
                "composio.dev", "backend.composio.dev",
                "e2b.dev", "api.e2b.dev",
                "browser-use.com", "cloud.browser-use.com",
                "firecrawl.dev", "api.firecrawl.dev",
                "tavily.com", "api.tavily.com",
                "exa.ai", "api.exa.ai",
                "mem0.ai", "api.mem0.ai"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "ai_agents_web_crawlers",
            name: "AI Web Agents & Crawlers (GPTBot, Perplexity, Mistral)",
            subtitleFA: "ایجنت‌ها و خزنده‌های وب رسمی OpenAI، Perplexity و Mistral با آپدیت خودکار رنج IP",
            subtitleEN: "Official AI Web Agents & Bots (OpenAI, Perplexity, Mistral) with Auto-Updating IPs",
            category: .aiAgents,
            icon: "ant.circle.fill",
            domains: [
                "operator.chatgpt.com",
                "chatgpt.com",
                "perplexity.ai",
                "mistral.ai",
                "anthropic.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: [
                "https://openai.com/gptbot.json",
                "https://openai.com/chatgpt-user.json",
                "https://openai.com/searchbot.json",
                "https://www.perplexity.ai/perplexitybot.json",
                "https://www.perplexity.ai/perplexity-user.json",
                "https://mistral.ai/mistralai-user-ips.json"
            ]
        )
    ]

    static let gamingProfiles: [ServiceBlockProfile] = [
        ServiceBlockProfile(
            id: "valve_steam",
            name: "Valve / Steam",
            subtitleFA: "فروشگاه استیم، کامیونیتی، CDN و رنج‌های IP رسمی Valve",
            subtitleEN: "Steam Store, Community, CDN & Official Valve CIDRs",
            category: .gaming,
            icon: "gamecontroller.fill",
            domains: [
                "steampowered.com", "store.steampowered.com", "api.steampowered.com",
                "steamcommunity.com", "steamstatic.com", "steamcontent.com",
                "steamgames.com", "valvesoftware.com"
            ],
            cidrRanges: [
                "162.254.192.0/21", "155.133.224.0/19", "185.25.180.0/22",
                "192.69.96.0/22", "205.196.6.0/24", "208.64.200.0/22", "208.78.164.0/22"
            ],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS32590"]
        ),
        ServiceBlockProfile(
            id: "riot_games",
            name: "Riot Games",
            subtitleFA: "ولورانت، لیگ آو لجندز، کلاینت Riot و رنج‌های IP رسمی",
            subtitleEN: "Valorant, League of Legends, Riot Client & Official CIDRs",
            category: .gaming,
            icon: "flame.fill",
            domains: [
                "riotgames.com", "auth.riotgames.com", "leagueoflegends.com",
                "playvalorant.com", "riotcdn.net", "clientconfig.rpg.riotgames.com"
            ],
            cidrRanges: ["104.160.128.0/19", "162.249.72.0/21", "192.207.0.0/24"],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS6507"]
        ),
        ServiceBlockProfile(
            id: "epic_games",
            name: "Epic Games (Fortnite)",
            subtitleFA: "فروشگاه اپیک گیمز، لانچر، فورتنایت و سرویس‌های Unreal",
            subtitleEN: "Epic Games Store, Launcher, Fortnite & Unreal Services",
            category: .gaming,
            icon: "bolt.shield.fill",
            domains: [
                "epicgames.com", "store.epicgames.com", "fortnite.com",
                "unrealengine.com", "epicgames.dev", "ol.epicgames.com",
                "account-public-service-prod.ol.epicgames.com",
                "launcher-public-service-prod06.ol.epicgames.com"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "blizzard_activision",
            name: "Activision Blizzard (Battle.net)",
            subtitleFA: "بتل‌نت، کال آو دیوتی، WoW، اوورواچ و رنج‌های IP رسمی",
            subtitleEN: "Battle.net, Call of Duty, WoW, Overwatch & Official CIDRs",
            category: .gaming,
            icon: "snowflake",
            domains: [
                "blizzard.com", "battle.net", "us.actual.battle.net", "eu.actual.battle.net",
                "activision.com", "callofduty.com", "worldofwarcraft.com", "overwatch.blizzard.com"
            ],
            cidrRanges: ["137.221.64.0/18", "185.60.112.0/22", "24.105.0.0/18"],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS57976"]
        ),
        ServiceBlockProfile(
            id: "roblox",
            name: "Roblox",
            subtitleFA: "بازی‌های روبلاکس، API و رنج IP رسمی",
            subtitleEN: "Roblox Games, API, CDN & Official CIDR",
            category: .gaming,
            icon: "cube.fill",
            domains: ["roblox.com", "apis.roblox.com", "auth.roblox.com", "games.roblox.com", "rbxcdn.com", "robloxlabs.com"],
            cidrRanges: ["128.116.0.0/17"],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: false,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS22697"]
        ),
        ServiceBlockProfile(
            id: "electronic_arts",
            name: "Electronic Arts (EA / Origin)",
            subtitleFA: "اپلیکیشن EA، Origin و EA Play",
            subtitleEN: "EA App, Origin, EA Play & Account Gateway",
            category: .gaming,
            icon: "sportscourt.fill",
            domains: ["ea.com", "origin.com", "eaplay.com", "accounts.ea.com", "gateway.ea.com", "river.data.ea.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: ["https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS36561"]
        ),
        ServiceBlockProfile(
            id: "ubisoft",
            name: "Ubisoft",
            subtitleFA: "یوبیسافت کانکت، Uplay و سرویس‌های آنلاین",
            subtitleEN: "Ubisoft Connect, Uplay & Online Services",
            category: .gaming,
            icon: "globe.americas.fill",
            domains: ["ubisoft.com", "ubi.com", "ubisoftconnect.com", "public-ubiservices.ubi.com", "uplay.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "playstation_sony",
            name: "PlayStation Network (Sony)",
            subtitleFA: "فروشگاه PSN و شبکه سرگرمی سونی",
            subtitleEN: "PSN Store, Auth & Sony Entertainment Network",
            category: .gaming,
            icon: "circle.grid.cross.fill",
            domains: ["playstation.com", "store.playstation.com", "playstation.net", "sonyentertainmentnetwork.com", "auth.api.sonyentertainmentnetwork.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "xbox_minecraft",
            name: "Xbox Live & Minecraft",
            subtitleFA: "ایکس‌باکس لایو و سرورهای ماینکرفت / Mojang",
            subtitleEN: "Xbox Live, Minecraft & Mojang Auth Servers",
            category: .gaming,
            icon: "square.grid.2x2.fill",
            domains: ["xbox.com", "xboxlive.com", "minecraft.net", "mojang.com", "sessionserver.mojang.com", "authserver.mojang.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "nintendo",
            name: "Nintendo",
            subtitleFA: "سرویس‌های آنلاین و اکانت نینتندو",
            subtitleEN: "Nintendo Accounts, eShop & Online Services",
            category: .gaming,
            icon: "dpad.fill",
            domains: ["nintendo.com", "nintendo.net", "nintendo.co.jp", "accounts.nintendo.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "rockstar_take2",
            name: "Rockstar Games & 2K",
            subtitleFA: "راک‌استار Social Club، GTA Online و Take-Two",
            subtitleEN: "Rockstar Social Club, GTA Online & Take-Two",
            category: .gaming,
            icon: "star.fill",
            domains: ["rockstargames.com", "socialclub.rockstargames.com", "rsg.sc", "take2games.com", "2k.com"],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        ),
        ServiceBlockProfile(
            id: "discord_twitch",
            name: "Discord & Twitch",
            subtitleFA: "چت صوتی دیسکورد و استریم توییچ",
            subtitleEN: "Discord Voice/Chat & Twitch Streaming",
            category: .gaming,
            icon: "headphones",
            domains: [
                "discord.com", "discord.gg", "discordapp.com", "discordapp.net", "discord.media", "gateway.discord.gg",
                "twitch.tv", "ttvnw.net", "jtvnw.net", "gql.twitch.tv"
            ],
            cidrRanges: [],
            sharedCIDRWarningFA: nil,
            sharedCIDRWarningEN: nil,
            usesSharedCDN: true,
            officialFeedURLs: []
        )
    ]

    static func profile(id: String) -> ServiceBlockProfile? {
        allProfiles.first { $0.id == id }
    }
}

// MARK: - /etc/hosts & CIDR Validation Helpers

enum HostsBlockerHelper {
    static let hostsFilePath = "/etc/hosts"
    static let tempHostsFilePath = "/tmp/ipkillswitch.hosts.tmp"
    static let startMarker = "# >>> IPKillSwitch Service Blocker START >>>"
    static let endMarker = "# <<< IPKillSwitch Service Blocker END <<<"

    static let knownDoHResolverIPs: [String] = [
        "1.1.1.1", "1.0.0.1",
        "8.8.8.8", "8.8.4.4",
        "9.9.9.9", "149.112.112.112",
        "208.67.222.222", "208.67.220.220",
        "94.140.14.14", "94.140.15.15",
        "2606:4700:4700::1111", "2606:4700:4700::1001",
        "2001:4860:4860::8888", "2001:4860:4860::8844",
        "2620:fe::fe"
    ]

    static let knownDoHDomains: [String] = [
        "dns.google", "dns.google.com",
        "cloudflare-dns.com", "mozilla.cloudflare-dns.com", "chrome.cloudflare-dns.com", "one.one.one.one",
        "dns.quad9.net", "doh.opendns.com", "dns.nextdns.io", "dns.adguard-dns.com", "doh.cleanbrowsing.org"
    ]

    static func isValidIPOrCIDR(_ entry: String) -> Bool {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !trimmed.contains("/") {
            return ThreatScannerService.isValidIP(trimmed)
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        let ipPart = String(parts[0])
        var sin = sockaddr_in()
        if ipPart.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
            return (1...32).contains(prefix)
        }
        var sin6 = sockaddr_in6()
        if ipPart.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
            return (1...128).contains(prefix)
        }
        return false
    }

    static func isValidInterfaceName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 16 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func normalizeDomain(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slashIdx = value.firstIndex(of: "/") {
            value = String(value[..<slashIdx])
        }
        if let queryIdx = value.firstIndex(of: "?") {
            value = String(value[..<queryIdx])
        }
        if let colonIdx = value.firstIndex(of: ":") {
            value = String(value[..<colonIdx])
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard isValidDomain(value) else { return nil }
        return value
    }

    static func isValidDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.count <= 253, trimmed.contains(".") else { return false }
        guard !trimmed.hasPrefix("."), !trimmed.hasSuffix("."), !trimmed.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let labels = trimmed.split(separator: ".")
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return false }
            if label.hasPrefix("-") || label.hasSuffix("-") { return false }
        }
        if ThreatScannerService.isValidIP(trimmed) { return false }
        return true
    }

    static func expandedDomains(from domains: Set<String>) -> [String] {
        var result = Set<String>()
        for raw in domains {
            guard let domain = normalizeDomain(raw) else { continue }
            result.insert(domain)
            let dotCount = domain.filter { $0 == "." }.count
            if dotCount == 1 && !domain.hasPrefix("www.") {
                result.insert("www.\(domain)")
            }
        }
        return result.sorted()
    }

    static func strippingManagedBlock(from hostsContent: String) -> String {
        let lines = hostsContent.components(separatedBy: .newlines)
        var output: [String] = []
        var insideBlock = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces) == startMarker {
                insideBlock = true
                continue
            }
            if line.trimmingCharacters(in: .whitespaces) == endMarker {
                insideBlock = false
                continue
            }
            if !insideBlock {
                output.append(line)
            }
        }
        while let last = output.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            output.removeLast()
        }
        return output.joined(separator: "\n") + "\n"
    }

    static func prepareTempHostsFile(blockedDomains: Set<String>) throws {
        let current = (try? String(contentsOfFile: hostsFilePath, encoding: .utf8)) ?? "127.0.0.1 localhost\n::1 localhost\n"
        let base = strippingManagedBlock(from: current)
        let expanded = expandedDomains(from: blockedDomains)
        let updated: String
        if expanded.isEmpty {
            updated = base
        } else {
            var blockLines = [
                "",
                startMarker,
                "# Managed automatically by IPKillSwitch. Do not edit inside this block."
            ]
            for domain in expanded {
                blockLines.append("0.0.0.0 \(domain)")
                blockLines.append(":: \(domain)")
            }
            blockLines.append(endMarker)
            blockLines.append("")
            updated = base + blockLines.joined(separator: "\n")
        }
        try updated.write(toFile: tempHostsFilePath, atomically: true, encoding: .utf8)
    }

    static func resolveDomainsToIPs(_ domains: Set<String>) async -> Set<String> {
        let valid = domains.compactMap { normalizeDomain($0) }.sorted()
        guard !valid.isEmpty else { return [] }
        var resolved = Set<String>()
        let chunkSize = 20
        var idx = 0
        while idx < valid.count {
            let end = min(idx + chunkSize, valid.count)
            let chunk = Array(valid[idx..<end])
            idx = end
            var args = ["+short", "+time=2", "+tries=1", "@1.1.1.1"]
            for d in chunk {
                args.append(contentsOf: [d, "A", d, "AAAA"])
            }
            let res = await ThreatScannerService.runCommand("/usr/bin/dig", arguments: args, timeout: 6.0)
            guard res.exitCode == 0 else { continue }
            for line in res.stdout.components(separatedBy: .newlines) {
                let ip = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard ThreatScannerService.isValidIP(ip) else { continue }
                if ip == "0.0.0.0" || ip == "::" || ip == "::1" || ThreatScannerService.isPrivateOrLocalIP(ip) {
                    continue
                }
                resolved.insert(ip)
            }
        }
        return resolved
    }
}

// MARK: - Automatic Company IP Feed Parser

enum CompanyIPFeedParser {
    /// Ensures an IP or CIDR is a valid, public, non-overly-broad range safe for pf blocking.
    static func isSafePublicCIDR(_ entry: String) -> Bool {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HostsBlockerHelper.isValidIPOrCIDR(trimmed) else { return false }

        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        let ipPart = String(parts[0])
        if ipPart == "0.0.0.0" || ipPart == "::" || ipPart == "::1" || ThreatScannerService.isPrivateOrLocalIP(ipPart) {
            return false
        }

        // Strict IPv4 public range & prefix safety check
        var sin = sockaddr_in()
        if ipPart.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
            let octets = ipPart.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { return false }
            if octets[0] == 0 || octets[0] == 10 || octets[0] == 127 || octets[0] >= 224 { return false }
            if octets[0] == 169 && octets[1] == 254 { return false }
            if octets[0] == 172 && (16...31).contains(octets[1]) { return false }
            if octets[0] == 192 && octets[1] == 168 { return false }
            if parts.count == 2 {
                guard let prefix = Int(parts[1]), (8...32).contains(prefix) else { return false }
            }
            return true
        }

        // Strict IPv6 public range & prefix safety check
        var sin6 = sockaddr_in6()
        if ipPart.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
            let lower = ipPart.lowercased()
            if lower.hasPrefix("fe80:") || lower.hasPrefix("fc") || lower.hasPrefix("fd") || lower.hasPrefix("ff") {
                return false
            }
            if parts.count == 2 {
                guard let prefix = Int(parts[1]), (16...128).contains(prefix) else { return false }
            }
            return true
        }

        return false
    }

    /// Parses official JSON/plaintext IP feeds from Google, OpenAI, Perplexity, Mistral, GitHub Meta, and RIPEstat ASN APIs.
    static func extractSafePublicCIDRs(from data: Data, sourceURL: String) -> [String] {
        var found = Set<String>()

        if let jsonObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            // 1. GitHub Meta API: extract specifically "copilot" ranges so normal GitHub traffic isn't unintentionally blocked
            if sourceURL.lowercased().contains("api.github.com/meta") {
                if let copilotList = jsonObj["copilot"] as? [String] {
                    for entry in copilotList where isSafePublicCIDR(entry) {
                        found.insert(entry.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
                return found.sorted()
            }

            // 2. Google / OpenAI / Perplexity / Mistral JSON format: {"prefixes": [{"ipv4Prefix": "...", "ipv6Prefix": "..."}]}
            if let prefixes = jsonObj["prefixes"] as? [[String: Any]] {
                for item in prefixes {
                    for key in ["ipv4Prefix", "ipv6Prefix", "prefix", "ip_prefix", "ipv6_prefix", "cidr"] {
                        if let val = item[key] as? String, isSafePublicCIDR(val) {
                            found.insert(val.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    }
                }
            }

            // 3. RIPEstat announced-prefixes format: {"data": {"prefixes": [{"prefix": "..."}]}}
            if let dataObj = jsonObj["data"] as? [String: Any],
               let prefixes = dataObj["prefixes"] as? [[String: Any]] {
                for item in prefixes {
                    if let val = item["prefix"] as? String, isSafePublicCIDR(val) {
                        found.insert(val.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }

            // 4. Generic array fields if present (e.g. {"cidrs": [...]})
            for key in ["cidrs", "ips", "ranges"] {
                if let arr = jsonObj[key] as? [String] {
                    for entry in arr where isSafePublicCIDR(entry) {
                        found.insert(entry.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }

            if !found.isEmpty {
                return found.sorted()
            }
        }

        // 5. Fallback: newline-delimited plaintext CIDR list
        if let text = String(data: data, encoding: .utf8) {
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
                let token = line.split(whereSeparator: { $0.isWhitespace || $0 == "," }).first.map(String.init) ?? line
                if isSafePublicCIDR(token) {
                    found.insert(token)
                }
            }
        }

        return found.sorted()
    }
}

// MARK: - Service Blocker & Anti-Tunnel Controller

@MainActor
final class ServiceBlockerController: ObservableObject {
    // AI, AI Agents & Gaming Blocker
    @Published var blockedServiceIDs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(blockedServiceIDs), forKey: "ipks_blocked_services") }
    }
    @Published var customBlockedDomains: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(customBlockedDomains), forKey: "ipks_custom_domains") }
    }
    @Published var customBlockedCIDRs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(customBlockedCIDRs), forKey: "ipks_custom_cidrs") }
    }
    @Published var blockDomainsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(blockDomainsEnabled, forKey: "ipks_block_domains_en") }
    }
    @Published var blockCIDRsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(blockCIDRsEnabled, forKey: "ipks_block_cidrs_en") }
    }
    @Published var includeGoogleSharedCIDRs: Bool = false {
        didSet { UserDefaults.standard.set(includeGoogleSharedCIDRs, forKey: "ipks_google_shared_cidrs") }
    }
    @Published var resolveDomainsToPFEnabled: Bool = false {
        didSet { UserDefaults.standard.set(resolveDomainsToPFEnabled, forKey: "ipks_resolve_domains_pf") }
    }
    @Published var resolvedIPs: Set<String> = []

    // Automatic Company IP Feed Updater
    @Published var autoUpdateCompanyIPs: Bool = true {
        didSet { UserDefaults.standard.set(autoUpdateCompanyIPs, forKey: "ipks_auto_update_company_ips") }
    }
    @Published var dynamicCIDRsByProfile: [String: [String]] = [:] {
        didSet {
            if let data = try? JSONEncoder().encode(dynamicCIDRsByProfile) {
                UserDefaults.standard.set(data, forKey: "ipks_dynamic_profile_cidrs")
            }
        }
    }
    @Published var lastIPFeedUpdate: Date? = nil {
        didSet {
            if let dt = lastIPFeedUpdate {
                UserDefaults.standard.set(dt.timeIntervalSince1970, forKey: "ipks_last_ip_feed_update")
            } else {
                UserDefaults.standard.removeObject(forKey: "ipks_last_ip_feed_update")
            }
        }
    }
    @Published var isUpdatingIPFeeds: Bool = false
    @Published var lastIPFeedSummary: String? = nil

    // Anti-Tunnel & VPN Bypass Guard
    @Published var strictVPNOnlyGuard: Bool = false {
        didSet { UserDefaults.standard.set(strictVPNOnlyGuard, forKey: "ipks_antitunnel_strict_vpn") }
    }
    @Published var blockSelfTunnelingProtocols: Bool = false {
        didSet { UserDefaults.standard.set(blockSelfTunnelingProtocols, forKey: "ipks_antitunnel_ports") }
    }
    @Published var blockDoHAndDoT: Bool = false {
        didSet { UserDefaults.standard.set(blockDoHAndDoT, forKey: "ipks_antitunnel_doh_dot") }
    }
    @Published var blockSSHTunneling: Bool = false {
        didSet { UserDefaults.standard.set(blockSSHTunneling, forKey: "ipks_antitunnel_ssh") }
    }
    @Published var allowedVPNServerIP: String = "" {
        didSet { UserDefaults.standard.set(allowedVPNServerIP, forKey: "ipks_antitunnel_vpn_ip") }
    }
    @Published var antiTunnelProcessGuard: Bool = true {
        didSet { UserDefaults.standard.set(antiTunnelProcessGuard, forKey: "ipks_antitunnel_proc_guard") }
    }
    @Published var autoKillTunnelProcesses: Bool = false {
        didSet { UserDefaults.standard.set(autoKillTunnelProcesses, forKey: "ipks_antitunnel_autokill") }
    }

    @Published var isApplying: Bool = false
    @Published var isResolving: Bool = false
    @Published var hasPendingChanges: Bool = false
    @Published var lastStatusMessage: String? = nil

    private static let pfAnchor = "com.ipkillswitch.blocker"
    private static let pfFile = "/tmp/ipkillswitch_blocker.pf.conf"

    init() {
        let ud = UserDefaults.standard
        if let s = ud.stringArray(forKey: "ipks_blocked_services") { blockedServiceIDs = Set(s) }
        if let d = ud.stringArray(forKey: "ipks_custom_domains") { customBlockedDomains = Set(d) }
        if let c = ud.stringArray(forKey: "ipks_custom_cidrs") { customBlockedCIDRs = Set(c) }
        if ud.object(forKey: "ipks_block_domains_en") != nil { blockDomainsEnabled = ud.bool(forKey: "ipks_block_domains_en") }
        if ud.object(forKey: "ipks_block_cidrs_en") != nil { blockCIDRsEnabled = ud.bool(forKey: "ipks_block_cidrs_en") }
        includeGoogleSharedCIDRs = ud.bool(forKey: "ipks_google_shared_cidrs")
        resolveDomainsToPFEnabled = ud.bool(forKey: "ipks_resolve_domains_pf")
        strictVPNOnlyGuard = ud.bool(forKey: "ipks_antitunnel_strict_vpn")
        blockSelfTunnelingProtocols = ud.bool(forKey: "ipks_antitunnel_ports")
        blockDoHAndDoT = ud.bool(forKey: "ipks_antitunnel_doh_dot")
        blockSSHTunneling = ud.bool(forKey: "ipks_antitunnel_ssh")
        allowedVPNServerIP = ud.string(forKey: "ipks_antitunnel_vpn_ip") ?? ""
        if ud.object(forKey: "ipks_antitunnel_proc_guard") != nil { antiTunnelProcessGuard = ud.bool(forKey: "ipks_antitunnel_proc_guard") }
        autoKillTunnelProcesses = ud.bool(forKey: "ipks_antitunnel_autokill")
        if ud.object(forKey: "ipks_auto_update_company_ips") != nil {
            autoUpdateCompanyIPs = ud.bool(forKey: "ipks_auto_update_company_ips")
        }
        if let rawData = ud.data(forKey: "ipks_dynamic_profile_cidrs"),
           let decoded = try? JSONDecoder().decode([String: [String]].self, from: rawData) {
            dynamicCIDRsByProfile = decoded
        }
        let ts = ud.double(forKey: "ipks_last_ip_feed_update")
        if ts > 0 {
            lastIPFeedUpdate = Date(timeIntervalSince1970: ts)
        }
    }

    var blockedAICount: Int {
        ServiceBlockCatalog.aiProfiles.filter { blockedServiceIDs.contains($0.id) }.count
    }

    var blockedAIAgentsCount: Int {
        ServiceBlockCatalog.aiAgentProfiles.filter { blockedServiceIDs.contains($0.id) }.count
    }

    var blockedGamingCount: Int {
        ServiceBlockCatalog.gamingProfiles.filter { blockedServiceIDs.contains($0.id) }.count
    }

    var allAIBlocked: Bool {
        ServiceBlockCatalog.aiProfiles.allSatisfy { blockedServiceIDs.contains($0.id) }
    }

    var allAIAgentsBlocked: Bool {
        ServiceBlockCatalog.aiAgentProfiles.allSatisfy { blockedServiceIDs.contains($0.id) }
    }

    var allGamingBlocked: Bool {
        ServiceBlockCatalog.gamingProfiles.allSatisfy { blockedServiceIDs.contains($0.id) }
    }

    var totalDynamicCIDRCount: Int {
        dynamicCIDRsByProfile.values.reduce(0) { $0 + $1.count }
    }

    func effectiveCIDRs(for profile: ServiceBlockProfile) -> [String] {
        var combined = Set(profile.cidrRanges)
        if let dyn = dynamicCIDRsByProfile[profile.id] {
            combined.formUnion(dyn)
        }
        return combined.sorted()
    }

    func dynamicOnlyCIDRCount(for profile: ServiceBlockProfile) -> Int {
        guard let dyn = dynamicCIDRsByProfile[profile.id], !dyn.isEmpty else { return 0 }
        let base = Set(profile.cidrRanges)
        return Set(dyn).subtracting(base).count
    }

    func shouldAutoUpdateIPFeeds(now: Date = Date(), intervalHours: Double = 24.0) -> Bool {
        guard autoUpdateCompanyIPs else { return false }
        guard let last = lastIPFeedUpdate else { return true }
        return now.timeIntervalSince(last) >= intervalHours * 3600.0
    }

    @discardableResult
    func refreshCompanyIPFeeds(
        vpnInterfaces: [String],
        allowLAN: Bool,
        l10n: L10n,
        autoApplyIfPasswordless: Bool = false,
        isPasswordlessReady: Bool = false
    ) async -> (updatedProfiles: Int, totalCIDRs: Int, failedFeeds: Int) {
        guard !isUpdatingIPFeeds else { return (0, totalDynamicCIDRCount, 0) }
        isUpdatingIPFeeds = true
        defer { isUpdatingIPFeeds = false }

        let profilesWithFeeds = ServiceBlockCatalog.allProfiles.filter { !$0.officialFeedURLs.isEmpty }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": "IPKillSwitch/\(AppInfo.version)"]
        let session = URLSession(configuration: config)

        var updatedProfiles = 0
        var failedFeeds = 0
        var blockedProfileChanged = false

        await withTaskGroup(of: (profileID: String, cidrs: [String], failures: Int).self) { group in
            for profile in profilesWithFeeds {
                group.addTask {
                    var merged = Set<String>()
                    var localFailures = 0
                    for urlString in profile.officialFeedURLs {
                        guard let url = URL(string: urlString) else {
                            localFailures += 1
                            continue
                        }
                        do {
                            let (data, response) = try await session.data(from: url)
                            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                                localFailures += 1
                                continue
                            }
                            let parsed = CompanyIPFeedParser.extractSafePublicCIDRs(from: data, sourceURL: urlString)
                            if parsed.isEmpty {
                                localFailures += 1
                            } else {
                                merged.formUnion(parsed)
                            }
                        } catch {
                            localFailures += 1
                        }
                    }
                    return (profile.id, merged.sorted(), localFailures)
                }
            }

            for await result in group {
                failedFeeds += result.failures
                if !result.cidrs.isEmpty {
                    let previous = dynamicCIDRsByProfile[result.profileID] ?? []
                    if previous != result.cidrs {
                        dynamicCIDRsByProfile[result.profileID] = result.cidrs
                        if blockedServiceIDs.contains(result.profileID) {
                            blockedProfileChanged = true
                        }
                    }
                    updatedProfiles += 1
                }
            }
        }

        let totalCIDRs = totalDynamicCIDRCount
        if updatedProfiles > 0 {
            lastIPFeedUpdate = Date()
            lastIPFeedSummary = l10n.t(
                "بروزرسانی خودکار IP: \(updatedProfiles) شرکت / \(totalCIDRs) رنج CIDR",
                "Auto-updated company IPs: \(updatedProfiles) providers / \(totalCIDRs) CIDRs"
            )
            if blockedProfileChanged {
                if autoApplyIfPasswordless && isPasswordlessReady {
                    await applyAllRules(vpnInterfaces: vpnInterfaces, allowLAN: allowLAN, l10n: l10n)
                } else {
                    hasPendingChanges = true
                }
            }
        } else {
            lastIPFeedSummary = l10n.t(
                "بروزرسانی IP شرکت‌ها ناموفق بود (اینترنت یا فید در دسترس نیست).",
                "Company IP feed update failed (network or feed unreachable)."
            )
        }

        return (updatedProfiles, totalCIDRs, failedFeeds)
    }

    var antiTunnelLockdownActive: Bool {
        strictVPNOnlyGuard || blockSelfTunnelingProtocols || blockDoHAndDoT || blockSSHTunneling
    }

    var fullAntiTunnelEnabled: Bool {
        strictVPNOnlyGuard && blockSelfTunnelingProtocols && blockDoHAndDoT
    }

    var activeBlockedDomains: Set<String> {
        var domains = customBlockedDomains
        if blockDomainsEnabled {
            for id in blockedServiceIDs {
                if let p = ServiceBlockCatalog.profile(id: id) {
                    domains.formUnion(p.domains)
                }
            }
        }
        if blockDoHAndDoT {
            domains.formUnion(HostsBlockerHelper.knownDoHDomains)
        }
        return domains
    }

    var activeBlockedCIDRs: Set<String> {
        var cidrs = customBlockedCIDRs
        if blockCIDRsEnabled {
            for id in blockedServiceIDs {
                guard let p = ServiceBlockCatalog.profile(id: id) else { continue }
                if p.id == ServiceBlockCatalog.googleAIProfileID && !includeGoogleSharedCIDRs {
                    continue
                }
                cidrs.formUnion(effectiveCIDRs(for: p))
            }
        }
        if resolveDomainsToPFEnabled {
            cidrs.formUnion(resolvedIPs)
        }
        return cidrs
    }

    func toggleService(_ id: String) {
        if blockedServiceIDs.contains(id) {
            blockedServiceIDs.remove(id)
        } else {
            blockedServiceIDs.insert(id)
        }
        hasPendingChanges = true
    }

    func addCustomDomain(_ raw: String) {
        guard let norm = HostsBlockerHelper.normalizeDomain(raw) else { return }
        customBlockedDomains.insert(norm)
        hasPendingChanges = true
    }

    func removeCustomDomain(_ domain: String) {
        customBlockedDomains.remove(domain)
        hasPendingChanges = true
    }

    func addCustomCIDR(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HostsBlockerHelper.isValidIPOrCIDR(trimmed) else { return }
        customBlockedCIDRs.insert(trimmed)
        hasPendingChanges = true
    }

    func removeCustomCIDR(_ cidr: String) {
        customBlockedCIDRs.remove(cidr)
        hasPendingChanges = true
    }

    func setAllBlocked(category: ServiceBlockCategory, blocked: Bool, vpnInterfaces: [String], allowLAN: Bool, l10n: L10n) async {
        let profiles = ServiceBlockCatalog.allProfiles.filter { $0.category == category }
        for p in profiles {
            if blocked {
                blockedServiceIDs.insert(p.id)
            } else {
                blockedServiceIDs.remove(p.id)
            }
        }
        hasPendingChanges = true
        await applyAllRules(vpnInterfaces: vpnInterfaces, allowLAN: allowLAN, l10n: l10n)
    }

    func toggleFullAntiTunnelLockdown(vpnInterfaces: [String], allowLAN: Bool, l10n: L10n) async {
        let enable = !fullAntiTunnelEnabled
        strictVPNOnlyGuard = enable
        blockSelfTunnelingProtocols = enable
        blockDoHAndDoT = enable
        antiTunnelProcessGuard = true
        hasPendingChanges = true
        await applyAllRules(vpnInterfaces: vpnInterfaces, allowLAN: allowLAN, l10n: l10n)
    }

    func generatePFRules(vpnInterfaces: [String], allowLAN: Bool) -> String {
        var lines: [String] = [
            "# IPKillSwitch AI/Gaming Blocker & Anti-Tunnel Guard",
            "# Anchor: \(Self.pfAnchor)",
            "set skip on lo0"
        ]

        let validCIDRs = activeBlockedCIDRs.filter { HostsBlockerHelper.isValidIPOrCIDR($0) }.sorted()
        if !validCIDRs.isEmpty {
            lines.append("")
            lines.append("# Blocked AI & Gaming IP / CIDR Ranges (\(validCIDRs.count))")
            lines.append("table <ipks_service_blocked> persist { \(validCIDRs.joined(separator: ", ")) }")
            lines.append("block drop out quick to <ipks_service_blocked>")
            lines.append("block drop in quick from <ipks_service_blocked>")
        }

        let trimmedVPN = allowedVPNServerIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if ThreatScannerService.isValidIP(trimmedVPN) && antiTunnelLockdownActive {
            lines.append("")
            lines.append("# Allow Configured VPN Server Endpoint")
            lines.append("pass out quick to \(trimmedVPN)")
        }

        if blockSelfTunnelingProtocols {
            lines.append("")
            lines.append("# Anti-Tunnel — Block Unauthorized Proxy, Tor, V2Ray, Shadowsocks & Nested VPN Ports")
            lines.append("block drop out quick proto tcp to any port { 1080, 1081, 3128, 7890, 7891, 8118, 8388, 9050, 9051, 9150, 10808, 10809, 1723 }")
            lines.append("block drop out quick proto { tcp, udp } to any port { 1194, 51820, 2408, 1701, 500, 4500 }")
        }

        if blockSSHTunneling {
            lines.append("")
            lines.append("# Anti-Tunnel — Block Outbound SSH Tunneling (TCP 22)")
            lines.append("block drop out quick proto tcp to any port 22")
        }

        if blockDoHAndDoT {
            lines.append("")
            lines.append("# Anti-Tunnel — Block DoT (853) & Direct Public DoH Resolvers")
            lines.append("table <ipks_doh_block> persist { \(HostsBlockerHelper.knownDoHResolverIPs.joined(separator: ", ")) }")
            lines.append("block drop out quick proto { tcp, udp } to any port 853")
            lines.append("block drop out quick proto { tcp, udp } to <ipks_doh_block> port { 443, 853 }")
        }

        if strictVPNOnlyGuard {
            let validIfaces = vpnInterfaces.filter { HostsBlockerHelper.isValidInterfaceName($0) }
            lines.append("")
            lines.append("# Strict VPN-Only Routing — Block all direct physical interface bypass (en0/en1)")
            lines.append("block drop out all")
            lines.append("pass out quick proto udp from any port 68 to any port 67")
            lines.append("pass out quick proto udp from any port 67 to any port 68")
            if allowLAN {
                lines.append("pass out quick to 192.168.0.0/16")
                lines.append("pass out quick to 10.0.0.0/8")
                lines.append("pass out quick to 172.16.0.0/12")
                lines.append("pass out quick to fe80::/10")
            }
            for iface in validIfaces {
                lines.append("pass out quick on \(iface) all")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    func applyAllRules(vpnInterfaces: [String], allowLAN: Bool, l10n: L10n) async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }

        if resolveDomainsToPFEnabled && !activeBlockedDomains.isEmpty {
            isResolving = true
            resolvedIPs = await HostsBlockerHelper.resolveDomainsToIPs(activeBlockedDomains)
            isResolving = false
        } else if !resolveDomainsToPFEnabled {
            resolvedIPs = []
        }

        let pfRules = generatePFRules(vpnInterfaces: vpnInterfaces, allowLAN: allowLAN)
        do {
            try pfRules.write(toFile: Self.pfFile, atomically: true, encoding: .utf8)
            try HostsBlockerHelper.prepareTempHostsFile(blockedDomains: activeBlockedDomains)
        } catch {
            lastStatusMessage = error.localizedDescription
            return
        }

        let hasPFRules = !activeBlockedCIDRs.filter({ HostsBlockerHelper.isValidIPOrCIDR($0) }).isEmpty || antiTunnelLockdownActive

        // Try passwordless sudo first to avoid repeated admin prompts
        var sudoOK = false
        let pfSudoRes: (stdout: String, stderr: String, exitCode: Int32)
        if hasPFRules {
            pfSudoRes = await ThreatScannerService.runCommand(
                "/usr/bin/sudo",
                arguments: ["-n", "/sbin/pfctl", "-a", Self.pfAnchor, "-f", Self.pfFile]
            )
            if pfSudoRes.exitCode == 0 {
                _ = await ThreatScannerService.runCommand("/usr/bin/sudo", arguments: ["-n", "/sbin/pfctl", "-e"])
            }
        } else {
            pfSudoRes = await ThreatScannerService.runCommand(
                "/usr/bin/sudo",
                arguments: ["-n", "/sbin/pfctl", "-a", Self.pfAnchor, "-F", "all"]
            )
        }
        if pfSudoRes.exitCode == 0 {
            let cpRes = await ThreatScannerService.runCommand(
                "/usr/bin/sudo",
                arguments: ["-n", "/bin/cp", HostsBlockerHelper.tempHostsFilePath, HostsBlockerHelper.hostsFilePath]
            )
            if cpRes.exitCode == 0 {
                _ = await ThreatScannerService.runCommand("/usr/bin/dscacheutil", arguments: ["-flushcache"])
                _ = await ThreatScannerService.runCommand("/usr/bin/sudo", arguments: ["-n", "/usr/bin/killall", "-HUP", "mDNSResponder"])
                sudoOK = true
            }
        }

        let succeeded: Bool
        let errorText: String
        if sudoOK {
            succeeded = true
            errorText = ""
        } else {
            var commands: [String] = []
            if hasPFRules {
                commands.append("/sbin/pfctl -e 2>/dev/null || true")
                commands.append("/sbin/pfctl -a \(Self.pfAnchor) -f \(Self.pfFile)")
            } else {
                commands.append("/sbin/pfctl -a \(Self.pfAnchor) -F all 2>/dev/null || true")
            }
            commands.append("/bin/cp \(HostsBlockerHelper.tempHostsFilePath) \(HostsBlockerHelper.hostsFilePath)")
            commands.append("/usr/bin/dscacheutil -flushcache 2>/dev/null || true")
            commands.append("/usr/bin/killall -HUP mDNSResponder 2>/dev/null || true")

            let res = await ThreatScannerService.runPrivileged(commands.joined(separator: "; "))
            succeeded = res.exitCode == 0
            errorText = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if succeeded {
            hasPendingChanges = false
            let dCount = HostsBlockerHelper.expandedDomains(from: activeBlockedDomains).count
            let cCount = activeBlockedCIDRs.count
            lastStatusMessage = l10n.t(
                "اعمال شد: \(dCount) دامنه در hosts و \(cCount) رنج IP در فایروال pf.",
                "Applied: \(dCount) host entries & \(cCount) IP/CIDR rules in pf."
            )
        } else {
            lastStatusMessage = errorText.isEmpty
                ? l10n.t("تأیید دسترسی ادمین لغو شد.", "Administrator authorization cancelled.")
                : errorText
        }
    }

    func emergencyFlushAll(l10n: L10n) async {
        isApplying = true
        defer { isApplying = false }

        let preparedHosts = (try? HostsBlockerHelper.prepareTempHostsFile(blockedDomains: [])) != nil

        // Try passwordless sudo first
        var sudoOK = false
        let flushRes = await ThreatScannerService.runCommand(
            "/usr/bin/sudo",
            arguments: ["-n", "/sbin/pfctl", "-a", Self.pfAnchor, "-F", "all"]
        )
        if flushRes.exitCode == 0 {
            if preparedHosts {
                let cpRes = await ThreatScannerService.runCommand(
                    "/usr/bin/sudo",
                    arguments: ["-n", "/bin/cp", HostsBlockerHelper.tempHostsFilePath, HostsBlockerHelper.hostsFilePath]
                )
                if cpRes.exitCode == 0 {
                    _ = await ThreatScannerService.runCommand("/usr/bin/dscacheutil", arguments: ["-flushcache"])
                    _ = await ThreatScannerService.runCommand("/usr/bin/sudo", arguments: ["-n", "/usr/bin/killall", "-HUP", "mDNSResponder"])
                    sudoOK = true
                }
            } else {
                sudoOK = true
            }
        }

        let succeeded: Bool
        if sudoOK {
            succeeded = true
        } else {
            var commands = ["/sbin/pfctl -a \(Self.pfAnchor) -F all 2>/dev/null || true"]
            if preparedHosts {
                commands.append("/bin/cp \(HostsBlockerHelper.tempHostsFilePath) \(HostsBlockerHelper.hostsFilePath)")
                commands.append("/usr/bin/dscacheutil -flushcache 2>/dev/null || true")
                commands.append("/usr/bin/killall -HUP mDNSResponder 2>/dev/null || true")
            }
            let res = await ThreatScannerService.runPrivileged(commands.joined(separator: "; "))
            succeeded = res.exitCode == 0
        }

        if succeeded {
            strictVPNOnlyGuard = false
            blockSelfTunnelingProtocols = false
            blockDoHAndDoT = false
            blockSSHTunneling = false
            hasPendingChanges = !blockedServiceIDs.isEmpty || !customBlockedDomains.isEmpty || !customBlockedCIDRs.isEmpty
            lastStatusMessage = l10n.t("تمام قوانین مسدودسازی و ضد تونل پاک شدند.", "All blocker & anti-tunnel rules flushed.")
        }
    }
}
