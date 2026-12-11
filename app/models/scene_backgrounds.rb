module SceneBackgrounds
  Entry = Data.define(:file, :location, :time, :weather)
  CATALOG = [
    [ "gate", "gate", "day", "clear" ],
    [ "gate-dusk", "gate", "dusk", "fog" ],
    [ "castle", "castle", "day", "clear" ],
    [ "village", "village", "day", "clear" ],
    [ "forest", "forest", "day", "clear" ],
    [ "forest-deep", "forest", "dusk", "cloudy" ],
    [ "tunnel", "tunnel", "any", "any" ],
    [ "mountain", "mountain", "day", "cloudy" ],
    [ "spring", "river", "day", "clear" ],
    [ "coast", "coast", "day", "cloudy" ],
    [ "winter", "road", "day", "snow" ],
    [ "ruin", "ruins", "day", "cloudy" ],
    [ "library", "interior", "any", "any" ],
    [ "tower", "tower", "day", "cloudy" ],
    [ "clearing", "clearing", "day", "clear" ],
    [ "sunset", "coast", "dusk", "clear" ],
    [ "forest-night", "forest", "night", "clear" ],
    [ "village-night", "village", "night", "clear" ],
    [ "castle-night", "castle", "night", "clear" ],
    [ "tower-night", "tower", "night", "clear" ]
  ].map { |file, location, time, weather| Entry.new("scenes/#{file}.webp", location, time, weather) }.freeze

  TAGS = {
    "location" => (CATALOG.map(&:location).uniq + %w[other]),
    "time" => %w[dawn day dusk night],
    "weather" => %w[clear cloudy fog rain snow]
  }.freeze
  OPENINGS = %w[gate forest-deep winter castle-night ruin clearing village tower-night village forest].freeze

  def self.opening(title)
    index = StartingScenes::SCENES.index { |scene| scene[:title] == title }
    key = index ? OPENINGS.fetch(index) : OPENINGS.first
    entry = CATALOG.find { |background| background.file == "scenes/#{key}.webp" }
    normalize(entry.to_h.stringify_keys)
  end

  def self.normalize(value)
    return {} unless value.is_a?(Hash)

    TAGS.each_with_object({}) do |(tag, options), tags|
      tags[tag] = value[tag] if options.include?(value[tag])
    end
  end

  def self.select(context)
    candidates = CATALOG.select { |entry| entry.location == context["location"] }
    candidates.max_by do |entry|
      (entry.time == context["time"] ? 4 : 0) + (entry.weather == context["weather"] ? 2 : 0)
    end || CATALOG.first
  end
end
