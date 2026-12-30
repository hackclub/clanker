# Turns away oversized requests before Rails reads them. The biggest thing anyone sends is a
# 5 MB screenshot plus a few form fields.
class RequestSizeLimit
  MAX_BYTES = 8.megabytes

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
    if env["CONTENT_LENGTH"].to_i > MAX_BYTES
      return [ 413, { "content-type" => "text/html; charset=utf-8" }, [ PAGE ] ]
    end
    @app.call(env)
  end
end

Rails.application.config.middleware.insert_before 0, RequestSizeLimit
