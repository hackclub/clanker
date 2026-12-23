# Ari posts here when a reviewer decides, corrects or takes back a ship.
# Any 2xx means "got it". Ari retries 5xx answers but gives up on 4xx.
class Webhooks::AriController < ApplicationController
  skip_forgery_protection # the signature proves who sent it

  def create
    return head :service_unavailable if Ari.settings[:webhook_secret].blank?

    body = request.raw_post
    delivery_id = request.headers["X-Ari-Delivery-Id"]
    return head :unauthorized unless Ari.genuine?(body: body, delivery_id: delivery_id,
      signature: request.headers["X-Ari-Signature"], timestamp: request.headers["X-Ari-Timestamp"])

    payload = JSON.parse(body)
    return head :bad_request unless payload.is_a?(Hash)

    webhook = AriWebhook.new(payload, delivery_id: delivery_id)
    return head :not_found unless webhook.project

    if (event = webhook.apply)
      project = webhook.project
      capture_event(event, { project_id: project.id, plan: project.plan, source: "ari" }, user: project.user)
    end
    head :no_content
  rescue JSON::ParserError
    head :bad_request
  end
end
