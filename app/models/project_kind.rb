# What someone made, and what Hack Club wants to see for it before it counts as shipped. From "What makes a project
# shipped" in the submission guidelines (GUIDELINES), so check there before changing a rule.
#
# link: what the playable link has to be. also: what else it needs. video: whether a demo video can be the link.
# code: whether the link can be the repo itself.
ProjectKind = Data.define(:key, :name, :link, :also, :video, :code) do
  def initialize(key:, name:, link:, also: [], video: false, code: false) = super
end

class ProjectKind
  GUIDELINES = "https://hackclub.gitbook.io/ysws-project-submission-guidelines/BLBRN8LIfoCZhFV6oMNR/what-makes-a-project-shipped"

  ALL = [
    new(key: "website", name: "Website or web app", link: "The live site, like one on GitHub Pages or Vercel. It has to stay online.",
      also: [ "If people need to log in, put a demo login in your README." ]),
    # Roblox and custom hardware may link a video or a README with everything in it, so a reviewer looks at those.
    new(key: "game", name: "Game", link: "A page where people can play it (itch.io works well), or a download for Windows, Mac or Linux.",
      also: [ "If it takes extra steps to open, explain them in your README.",
        "Roblox: publish it, and add a video of someone playing it. Runs on something unusual: link an emulator, or a video if there isn't one." ], video: true, code: true),
    new(key: "desktop", name: "Desktop app", link: "A download people can open on Windows, Mac or Linux, like a GitHub release or an app store page."),
    new(key: "mobile", name: "Mobile app", link: "The App Store or Google Play, or a test version, like TestFlight. An APK or IPA file is fine too.",
      also: [ "For an APK or IPA, explain how to install it in your README.", "None of those possible? Link a video that shows every feature." ], video: true),
    new(key: "cli", name: "Command-line tool", link: "A package people can install (npm, PyPI, crates.io), or a download that runs on Windows, Mac or Linux."),
    new(key: "library", name: "Library or package", link: "Its page on npm, PyPI, crates.io or similar.", also: [ "Your docs should cover every function." ]),
    new(key: "extension", name: "Browser extension", link: "Its page in the Chrome or Firefox store.",
      also: [ "Still in store review? Link a GitHub release with a ZIP and how to load it, and put proof that it's in review in your repo." ]),
    new(key: "bot", name: "Discord or Slack bot", link: "An invite link that adds the bot to a server.",
      also: [ "In your README, link a test server or channel where people can see it working.",
        "Can't afford to host it? Then your README needs full steps to run it, with one script if possible." ], code: true),
    new(key: "mod", name: "Mod or plugin", link: "Its page where people get mods for it, like Modrinth, CurseForge, the Steam Workshop or the VS Code store.",
      also: [ "Does publishing there cost money? Link a build with clear install steps instead." ]),
    new(key: "self_hosted", name: "Something people host themselves", link: "A demo anyone can open, or a one-command install. Docker images go on Docker Hub.", code: true),
    new(key: "hardware", name: "Hardware", link: "A video of it working, on YouTube, Vimeo or GitHub.",
      also: [ "Your repo needs a parts list with exact names, even for parts you already had.",
        "Add your schematic and PCB files if you made a board, or a wiring diagram if you didn't.",
        "Add 3D parts in a format people can edit, like STEP. STL alone isn't enough.",
        "Add the firmware, if it needs any." ], video: true, code: true),
    new(key: "contribution", name: "Contribution to someone else's project", link: "Your pull request.",
      also: [ "Say what you added, and link to where people can see it live." ]),
    new(key: "other", name: "Something else", link: "Anywhere people can try it in under 2 minutes, without knowing how to code.",
      also: [ "Not sure what counts? Ask us before you ship." ], video: true, code: true)
  ].freeze

  VIDEO_HOSTS = %w[youtube.com youtu.be vimeo.com].freeze

  def self.all = ALL
  def self.keys = ALL.map(&:key)
  def self.find(key) = ALL.find { |kind| kind.key == key }

  # What's wrong with a playable link for this kind, or nil. Only what's never allowed: a reviewer judges the rest.
  def problem_with(uri)
    host = uri.host.to_s.downcase.delete_prefix("www.")
    if !video && VIDEO_HOSTS.any? { |site| host == site || host.end_with?(".#{site}") }
      "can't be a video for this kind of project. People need to be able to try it themselves"
    elsif !code && host == "github.com" && uri.path.to_s.match?(%r{\A/[^/]+/[^/]+/?\z})
      "goes to your code, not to something people can try. #{link}"
    end
  end
end
