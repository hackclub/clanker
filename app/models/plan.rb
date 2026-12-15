# The AI plans people can earn. A $20 plan costs 3 hours; anything pricier costs 1 hour per $5.
# Prices were checked in December 2026 from third-party trackers: confirm them before launch.
Plan = Data.define(:key, :provider, :name, :price) do
  def hours
    price <= 20 ? 3 : (price / 5.0).ceil
  end

  def label
    "#{name} ($#{format_price}/mo, #{hours} hours)"
  end

  def format_price
    price == price.to_i ? price.to_i.to_s : format("%.2f", price)
  end
end

class Plan
  ALL = [
    new("chatgpt_plus",     "ChatGPT", "ChatGPT Plus",                   20),
    new("chatgpt_pro_100",  "ChatGPT", "ChatGPT Pro",                    100),
    new("chatgpt_pro_200",  "ChatGPT", "ChatGPT Pro (higher tier)",      200),
    new("chatgpt_pro_500",  "ChatGPT", "ChatGPT Pro (top tier)",         500),
    new("claude_pro",       "Claude",  "Claude Pro",                     20),
    new("claude_max",       "Claude",  "Claude Max",                     100),
    new("claude_ultra",     "Claude",  "Claude Ultra (was Max 20x)",     200),
    new("gemini_pro",       "Gemini",  "Google AI Pro",                  19.99),
    new("gemini_ultra_100", "Gemini",  "Google AI Ultra",                99.99),
    new("gemini_ultra_200", "Gemini",  "Google AI Ultra (higher tier)",  199.99),
    new("supergrok",        "Grok",    "SuperGrok",                      30),
    new("supergrok_heavy",  "Grok",    "SuperGrok Heavy",                300)
  ].freeze

  def self.all = ALL
  def self.keys = ALL.map(&:key)
  def self.find(key) = ALL.find { |plan| plan.key == key }
  def self.by_provider = ALL.group_by(&:provider)
end
