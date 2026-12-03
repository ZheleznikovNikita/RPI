require "tmpdir"

# Render the MIDI masters to the exact length of their musical cycle.
bpm = { calm: 72, battle: 144, tension: 54, mystery: 78, sad: 58, victory: 120 }
soundfont = File.expand_path(ARGV.fetch(0) { abort "Usage: ruby script/render_music.rb path/to/GeneralUser-GS.sf2" })
abort "SoundFont not found: #{soundfont}" unless File.file?(soundfont)

Dir.chdir(File.expand_path("..", __dir__)) do
  Dir.mktmpdir("rpi-music") do |tmp|
    bpm.each do |mood, tempo|
      seconds = (mood == :victory ? 32 : 128) * 60.0 / tempo
      wav = File.join(tmp, "#{mood}.wav")
      system(ENV.fetch("FLUIDSYNTH", "fluidsynth"), "-ni", "-q", "-T", "wav", "-F", wav,
        "-g", "0.8", soundfont, "music/#{mood}.mid", exception: true)
      system(ENV.fetch("FFMPEG", "ffmpeg"), "-hide_banner", "-loglevel", "error", "-y", "-i", wav,
        "-af", "afade=t=in:d=0.02,afade=t=out:st=#{seconds - 0.06}:d=0.06,volume=0.8",
        "-t", seconds.to_s, "-ar", "32000", "-b:a", "64k", "app/assets/music/#{mood}.mp3", exception: true)
    end
  end
end
