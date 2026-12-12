# A group can have a nil key even when the array's elements are strings.
class Groups
  def run(rows)
    groups = rows.group_by { |row| row.first }
    groups.each do |first, group|
      if first.nil?
        puts group
      end
    end

    rows.group_by { |row| row.last }.each do |last, group|
      if group.one? && group.none? { |row| row.empty? }
        puts group
      elsif last.nil?
        puts "empty rows"
      end
    end

    rows.group_by(&:first).each_key do |key|
      puts "empty" if key.nil?
    end

    rows.group_by { |row| row.last }.each_pair do |key, group|
      count = group.size
      puts count if key.nil?
    end
  end
end
