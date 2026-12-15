# Turns away oversized requests before Rails reads them. The biggest thing anyone sends is a
# 5 MB screenshot plus a few form fields.
class RequestSizeLimit
  MAX_BYTES = 8.megabytes

  def initialize(app) = @app = app

  def call(env)
    if env["CONTENT_LENGTH"].to_i > MAX_BYTES
      return [ 413, { "content-type" => "text/plain" }, [ "That upload is too big. Screenshots can be up to 5 MB." ] ]
    end
    @app.call(env)
  end
end

Rails.application.config.middleware.insert_before 0, RequestSizeLimit
