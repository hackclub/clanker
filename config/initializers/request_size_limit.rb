# Turns away oversized requests before Rails reads them. The biggest thing makers send is a
# 5 MB screenshot plus a few form fields. Reviewers also upload screen recordings, to one address only.
class RequestSizeLimit
  MAX_BYTES = 8.megabytes
  RECORDING_PATH = %r{\A/admin/submissions/\d+/recording\z}
  RECORDING_MAX_BYTES = 91.megabytes # Submission::RECORDING_MAX plus the form around it

  # Without the app's layout, because nothing of the app has run yet.
  PAGE = <<~HTML.freeze
    <!DOCTYPE html>
    <html lang="en">
    <head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>That picture is too big</title></head>
    <body><h1>That picture is too big</h1><p>Screenshots can be up to 5 MB. Go back and pick a smaller one, or crop it.</p><p><a href="/projects">Your projects</a></p></body>
    </html>
  HTML

  def initialize(app) = @app = app

  def call(env)
    recording = env["PATH_INFO"].to_s.match?(RECORDING_PATH)
    if env["CONTENT_LENGTH"].to_i > (recording ? RECORDING_MAX_BYTES : MAX_BYTES)
      return [ 413, { "content-type" => "text/plain" }, [ "That upload is too big. Recordings can be up to 90 MB." ] ] if recording
      return [ 413, { "content-type" => "text/html; charset=utf-8" }, [ PAGE ] ]
    end
    @app.call(env)
  end
end

Rails.application.config.middleware.insert_before 0, RequestSizeLimit
