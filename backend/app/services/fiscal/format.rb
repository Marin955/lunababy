module Fiscal
  # Value formats the Tax Administration expects. Receipt times are Croatian local time.
  module Format
    ZONE = "Europe/Zagreb".freeze

    module_function

    def local(time)
      time.in_time_zone(ZONE)
    end

    # "13.12.2026 22:05:31" (ZKI input)
    def datetime(time)
      local(time).strftime("%d.%m.%YT%H:%M:%S").sub("T", " ")
    end

    # "13.12.2026T22:05:31" (XML DatVrijeme)
    def xml_datetime(time)
      local(time).strftime("%d.%m.%YT%H:%M:%S")
    end

    # 3340 -> "33.40", -3340 -> "-33.40"
    def amount(cents)
      sign = cents.negative? ? "-" : ""
      format("%s%d.%02d", sign, cents.abs / 100, cents.abs % 100)
    end
  end
end
