# Parentheses do not change a known type.
class Lookups
  def first_claim
    claims = nil
    claim = (claims.is_a?(Array) ? claims[0] : nil)
    claim
  end
end
