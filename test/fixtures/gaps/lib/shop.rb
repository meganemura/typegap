class Point
  attr_reader :x
  def initialize(x) = @x = x
end

class Shop
  attr_reader :status, :name, :note, :flag, :items, :points, :mixed, :opts

  def old = 0
  def count = 0
  def log(msg) = nil
  def lookup = nil
  def ready? = "yes"
  def chain
    self
  end
  def size = 1
  def size=(v)
    v
  end
  def pick(v) = nil
  def wide = ""
  def twice = ""

  def run
    n = count
    old
    name&.upcase
    n.nil?
    if n then nil end
    name || "x"
    flag || true
    n.is_a?(Integer)
    n.is_a?(String)
    name.respond_to?(:upcase)
    flag2 = (n > 1)
    flag2 == true
    name.to_s
    "#{name}"
    "note: #{note}"
    "items: #{items}"
    "point: #{Point.new(1)}"
    case status
    when :open then 1
    end
    status == :pending
    name.strip
    items.map { _1 }
    v = log("a")
    s = lookup #: String
    t = name #: String
    points.sort
    mixed.sort
    items.select { _1 }.first
    [*opts]
    if n.nil? then puts "never" end
    p [n, v, s, t]
    # A later assignment can make a guard unnecessary again.
    first = items.first
    first = name
    first&.upcase
    if name == "init" then [] #: Array[String]
    else
      [name]
    end
  end
end

class Mappings
  def defaults(values)
    values.map do |attrs|
      if attrs.is_a?(String) || !(attrs.is_a?(Hash) || attrs.nil? || attrs.is_a?(FalseClass))
        next attrs
      end
      mapping = attrs || {}
      mapping
    end
  end
end

class Owners
  def row(index, fallback, hits)
    owner = hits.first || fallback
    [index, owner&.upcase]
  end
end

class Stock
  def remove(index)
    self.delete_at(index).nil?
  end
end

class Balances
  def overwrite(totals, key)
    amount = totals[key]
    totals[amount = 1] = amount ? amount : 0
  end

  def fetch_pair(parts)
    year, month = parts.fetch(:year), parts[:month]
    year ? year : month
  end
end

class Changes
  def overwrite(items)
    item = items.shift
    other = (item = "fixed")
    item ? other : "empty"
  end

  def default(items)
    item = items.shift || "fixed"
    item.nil?
  end
end
