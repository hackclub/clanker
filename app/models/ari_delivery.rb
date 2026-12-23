# One webhook from Ari that has been applied. See AriWebhook.
class AriDelivery < ApplicationRecord
  belongs_to :project
end
