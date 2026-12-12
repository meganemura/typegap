# A join always yields a string. A missing first element affects only the key.
class Groups
  def run(rows)
    groups = rows.group_by { |row| row.join }
    groups.each do |key, group|
      if key.nil?
        puts group
      end
    end

    rows.group_by { |row| row.first }.each do |key, group|
      if group.nil?
        puts key
      end
    end
  end
end
