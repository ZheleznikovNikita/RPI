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
  # Match completed movement in the narration, rather than a destination mentioned in the command.
  ARRIVAL = /(?:\A|[.!?]\s+)вы\s+(?:вошли|входите|зашли|заходите|спустились|спускаетесь|поднялись|поднимаетесь|вышли|выходите|попали|попадаете|оказались|оказываетесь)\s+(?:в|во|на|к)\s+([^.!?;,]+)/i
  ARRIVAL_LOCATIONS = {
    /\A(?:ночной |тёмный |густой )?лес\b/i => "forest",
    /\A(?:глубокую |тёмную |ледяную )?(?:пещеру|тоннель|туннель|подземелье|подвал|подземный проход)\b/i => "tunnel",
    /\A(?:деревню|поселение)\b/i => "village",
    /\A(?:город|крепость|замок)\b/i => "castle",
    /\A(?:башню|башне)\b/i => "tower",
    /\A(?:таверну|трактир|комнату|библиотеку|зал)\b/i => "interior",
    /\A(?:поляну|просеку)\b/i => "clearing",
    /\A(?:руины|развалины)\b/i => "ruins",
    /\A(?:дорогу|тракт|перекрёсток)\b/i => "road"
  }.freeze
  CAVE_DESCRIPTION = /(?:\A|[.!?]\s+)(?:в пещере\s+(?:тихо|темно|холодно|тепло|сыро)|пещера\s+(?:затихает|содрогается))\b/i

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

  def self.reply_context(value, narration:, previous:)
    tags = normalize(value)
    previous = normalize(previous)
    return tags if tags["location"] && tags["location"] != previous["location"]

    destination = narration.scan(ARRIVAL).reverse_each.filter_map do |(phrase)|
      ARRIVAL_LOCATIONS.find { |pattern, _| pattern.match?(phrase) }&.last
    end.first
    destination ||= "tunnel" if CAVE_DESCRIPTION.match?(narration)
    return tags unless destination && destination != previous["location"]

    { "location" => destination }
  end

  def self.select(context)
    candidates = CATALOG.select { |entry| entry.location == context["location"] }
    candidates.max_by do |entry|
      (entry.time == context["time"] ? 4 : 0) + (entry.weather == context["weather"] ? 2 : 0)
    end || CATALOG.first
  end
end
