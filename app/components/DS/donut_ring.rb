# A server-rendered segmented donut ring SVG, paired with the `donut-chart`
# Stimulus controller for hover/click interactivity and amount text fitting.
#
# Renders the annular arc paths inline so every donut ring paints on first paint
# without client-side chart geometry or D3 scripts (viewBox 100x100, corner
# radius, pad angle, minimum visible arc widening, overage/unused ordering).
class DS::DonutRing < DesignSystemComponent
  VIEW_BOX_SIZE = 100.0
  MIN_SEGMENT_ANGLE = 0.02
  PAD_ANGLE = 0.005
  EPSILON = 1e-12
  PATH_EPSILON = 1e-6
  TAU = 2.0 * Math::PI
  HALF_PI = Math::PI / 2.0

  attr_reader :segment_height, :segment_opacity, :unused_segment_id, :overage_segment_id

  def initialize(segments:, segment_height: 3.0, segment_opacity: 1.0, unused_segment_id: "unused", overage_segment_id: "overage")
    @segments = Array(segments)
    @segment_height = segment_height.to_f
    @segment_opacity = segment_opacity.to_f
    @unused_segment_id = unused_segment_id.to_s
    @overage_segment_id = overage_segment_id.to_s
  end

  def arcs
    @arcs ||= build_arcs
  end

  private
    def build_arcs
      prepared = prepare_segments
      return [] if prepared.empty?

      total = prepared.sum { |s| s[:amount] }
      return [] unless total.positive?

      outer_radius = VIEW_BOX_SIZE / 2.0
      inner_radius = outer_radius - segment_height
      angle = 0.0

      prepared.map do |segment|
        start_angle = angle
        end_angle = angle + (segment[:amount] / total) * TAU
        angle = end_angle

        {
          id: segment[:id],
          color: transform_color(segment[:id], segment[:color]),
          path: arc_path(
            inner_radius: inner_radius,
            outer_radius: outer_radius,
            start_angle: start_angle,
            end_angle: end_angle,
            corner_radius: segment_height,
            pad_angle: PAD_ANGLE
          )
        }
      end
    end

    def transform_color(id, color)
      return color if id == unused_segment_id || id == overage_segment_id || segment_opacity >= 1.0

      trimmed = color.to_s.strip
      if (match = /\A#([0-9a-f]{3}|[0-9a-f]{6})\z/i.match(trimmed))
        hex = match[1]
        hex = hex.chars.map { |c| c * 2 }.join if hex.length == 3
        r = hex[0, 2].to_i(16)
        g = hex[2, 2].to_i(16)
        b = hex[4, 2].to_i(16)
        "rgba(#{r}, #{g}, #{b}, #{segment_opacity})"
      elsif (match = /\Argba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*[\d.]+)?\s*\)\z/i.match(trimmed))
        "rgba(#{match[1]}, #{match[2]}, #{match[3]}, #{segment_opacity})"
      else
        color
      end
    end

    def prepare_segments
      normalized = @segments.map do |s|
        {
          id: (s[:id] || s["id"]).to_s,
          color: (s[:color] || s["color"]).to_s,
          amount: (s[:amount] || s["amount"]).to_f
        }
      end

      total = normalized.sum { |s| s[:amount] }
      return [] unless total.positive?

      min_amount = total * (MIN_SEGMENT_ANGLE / TAU)

      normalized
        .select { |s| s[:amount].positive? }
        .each_with_index
        .map do |s, idx|
          [ s.merge(amount: [ s[:amount], min_amount ].max), idx ]
        end
        .sort_by do |s, idx|
          priority = if s[:id] == overage_segment_id
            0
          elsif s[:id] == unused_segment_id
            2
          else
            1
          end
          [ priority, -s[:amount], idx ]
        end
        .map(&:first)
    end

    def arc_path(inner_radius:, outer_radius:, start_angle:, end_angle:, corner_radius:, pad_angle:)
      r0 = inner_radius
      r1 = outer_radius
      r0, r1 = r1, r0 if r1 < r0

      a0 = start_angle - HALF_PI
      a1 = end_angle - HALF_PI
      da = (a1 - a0).abs
      cw = a1 > a0

      path = SvgPath.new

      if r1 <= EPSILON
        path.move_to(0.0, 0.0)
      elsif da > TAU - EPSILON
        path.move_to(r1 * Math.cos(a0), r1 * Math.sin(a0))
        path.arc(0.0, 0.0, r1, a0, a1, !cw)
        if r0 > EPSILON
          path.move_to(r0 * Math.cos(a1), r0 * Math.sin(a1))
          path.arc(0.0, 0.0, r0, a1, a0, cw)
        end
      else
        a01 = a0
        a11 = a1
        a00 = a0
        a10 = a1
        da0 = da
        da1 = da
        ap = pad_angle / 2.0
        rp = ap > EPSILON ? Math.sqrt(r0 * r0 + r1 * r1) : 0.0
        rc = [ (r1 - r0).abs / 2.0, corner_radius ].min
        rc0 = rc
        rc1 = rc

        if rp > EPSILON
          p0 = r0 > EPSILON ? clamped_asin(rp / r0 * Math.sin(ap)) : 0.0
          p1 = clamped_asin(rp / r1 * Math.sin(ap))
          if (da0 -= 2.0 * p0) > EPSILON
            p0 *= cw ? 1.0 : -1.0
            a00 += p0
            a10 -= p0
          else
            da0 = 0.0
            a00 = a10 = (a0 + a1) / 2.0
          end
          if (da1 -= 2.0 * p1) > EPSILON
            p1 *= cw ? 1.0 : -1.0
            a01 += p1
            a11 -= p1
          else
            da1 = 0.0
            a01 = a11 = (a0 + a1) / 2.0
          end
        end

        x01 = r1 * Math.cos(a01)
        y01 = r1 * Math.sin(a01)
        x10 = r0 * Math.cos(a10)
        y10 = r0 * Math.sin(a10)

        if rc > EPSILON
          x11 = r1 * Math.cos(a11)
          y11 = r1 * Math.sin(a11)
          x00 = r0 * Math.cos(a00)
          y00 = r0 * Math.sin(a00)

          if da < Math::PI && (oc = intersect(x01, y01, x00, y00, x11, y11, x10, y10))
            ax = x01 - oc[0]
            ay = y01 - oc[1]
            bx = x11 - oc[0]
            by = y11 - oc[1]
            kc = 1.0 / Math.sin(clamped_acos((ax * bx + ay * by) / (Math.sqrt(ax * ax + ay * ay) * Math.sqrt(bx * bx + by * by))) / 2.0)
            lc = Math.sqrt(oc[0] * oc[0] + oc[1] * oc[1])
            rc0 = [ rc, (r0 - lc) / (kc - 1.0) ].min
            rc1 = [ rc, (r1 - lc) / (kc + 1.0) ].min
          end
        end

        if da1 > EPSILON
          if rc1 > EPSILON
            t0 = corner_tangents(x00, y00, x01, y01, r1, rc1, cw)
            t1 = corner_tangents(x11, y11, x10, y10, r1, rc1, cw)
            path.move_to(t0[:cx] + t0[:x01], t0[:cy] + t0[:y01])
            if rc1 < rc
              path.arc(t0[:cx], t0[:cy], rc1, Math.atan2(t0[:y01], t0[:x01]), Math.atan2(t1[:y01], t1[:x01]), !cw)
            else
              path.arc(t0[:cx], t0[:cy], rc1, Math.atan2(t0[:y01], t0[:x01]), Math.atan2(t0[:y11], t0[:x11]), !cw)
              path.arc(0.0, 0.0, r1, Math.atan2(t0[:cy] + t0[:y11], t0[:cx] + t0[:x11]), Math.atan2(t1[:cy] + t1[:y11], t1[:cx] + t1[:x11]), !cw)
              path.arc(t1[:cx], t1[:cy], rc1, Math.atan2(t1[:y11], t1[:x11]), Math.atan2(t1[:y01], t1[:x01]), !cw)
            end
          else
            path.move_to(x01, y01)
            path.arc(0.0, 0.0, r1, a01, a11, !cw)
          end
        else
          path.move_to(x01, y01)
        end

        if r0 > EPSILON && da0 > EPSILON
          if rc0 > EPSILON
            t0 = corner_tangents(x10, y10, x11, y11, r0, -rc0, cw)
            t1 = corner_tangents(x01, y01, x00, y00, r0, -rc0, cw)
            path.line_to(t0[:cx] + t0[:x01], t0[:cy] + t0[:y01])
            if rc0 < rc
              path.arc(t0[:cx], t0[:cy], rc0, Math.atan2(t0[:y01], t0[:x01]), Math.atan2(t1[:y01], t1[:x01]), !cw)
            else
              path.arc(t0[:cx], t0[:cy], rc0, Math.atan2(t0[:y01], t0[:x01]), Math.atan2(t0[:y11], t0[:x11]), !cw)
              path.arc(0.0, 0.0, r0, Math.atan2(t0[:cy] + t0[:y11], t0[:cx] + t0[:x11]), Math.atan2(t1[:cy] + t1[:y11], t1[:cx] + t1[:x11]), cw)
              path.arc(t1[:cx], t1[:cy], rc0, Math.atan2(t1[:y11], t1[:x11]), Math.atan2(t1[:y01], t1[:x01]), !cw)
            end
          else
            path.arc(0.0, 0.0, r0, a10, a00, cw)
          end
        else
          path.line_to(x10, y10)
        end
      end

      path.close_path
      path.to_s
    end

    def clamped_acos(x)
      return 0.0 if x > 1.0
      return Math::PI if x < -1.0

      Math.acos(x)
    end

    def clamped_asin(x)
      return HALF_PI if x >= 1.0
      return -HALF_PI if x <= -1.0

      Math.asin(x)
    end

    def intersect(x0, y0, x1, y1, x2, y2, x3, y3)
      x10 = x1 - x0
      y10 = y1 - y0
      x32 = x3 - x2
      y32 = y3 - y2
      t = y32 * x10 - x32 * y10
      return nil if t * t < EPSILON

      t = (x32 * (y0 - y2) - y32 * (x0 - x2)) / t
      [ x0 + t * x10, y0 + t * y10 ]
    end

    def corner_tangents(x0, y0, x1, y1, r1, rc, cw)
      x01 = x0 - x1
      y01 = y0 - y1
      lo = (cw ? rc : -rc) / Math.sqrt(x01 * x01 + y01 * y01)
      ox = lo * y01
      oy = -lo * x01
      x11 = x0 + ox
      y11 = y0 + oy
      x10 = x1 + ox
      y10 = y1 + oy
      x00 = (x11 + x10) / 2.0
      y00 = (y11 + y10) / 2.0
      dx = x10 - x11
      dy = y10 - y11
      d2 = dx * dx + dy * dy
      r = r1 - rc
      d = x11 * y10 - x10 * y11
      disc = [ 0.0, r * r * d2 - d * d ].max
      dd = (dy < 0 ? -1.0 : 1.0) * Math.sqrt(disc)
      cx0 = (d * dy - dx * dd) / d2
      cy0 = (-d * dx - dy * dd) / d2
      cx1 = (d * dy + dx * dd) / d2
      cy1 = (-d * dx + dy * dd) / d2
      dx0 = cx0 - x00
      dy0 = cy0 - y00
      dx1 = cx1 - x00
      dy1 = cy1 - y00

      if dx0 * dx0 + dy0 * dy0 > dx1 * dx1 + dy1 * dy1
        cx0 = cx1
        cy0 = cy1
      end

      {
        cx: cx0,
        cy: cy0,
        x01: -ox,
        y01: -oy,
        x11: cx0 * (r1 / r - 1.0),
        y11: cy0 * (r1 / r - 1.0)
      }
    end

    class SvgPath
      def initialize
        @commands = +""
        @x0 = @y0 = @x1 = @y1 = nil
      end

      def move_to(x, y)
        @x0 = @x1 = x
        @y0 = @y1 = y
        @commands << "M#{fmt(x)},#{fmt(y)}"
      end

      def line_to(x, y)
        @x1 = x
        @y1 = y
        @commands << "L#{fmt(x)},#{fmt(y)}"
      end

      def arc(cx, cy, r, a0, a1, ccw)
        dx = r * Math.cos(a0)
        dy = r * Math.sin(a0)
        x0 = cx + dx
        y0 = cy + dy
        cw = ccw ? 0 : 1
        da = ccw ? a0 - a1 : a1 - a0

        if @x1.nil?
          @commands << "M#{fmt(x0)},#{fmt(y0)}"
        elsif (@x1 - x0).abs > PATH_EPSILON || (@y1 - y0).abs > PATH_EPSILON
          @commands << "L#{fmt(x0)},#{fmt(y0)}"
        end

        return unless r.positive?

        da = da.remainder(TAU) + TAU if da < 0
        if da > TAU - PATH_EPSILON
          @x1 = x0
          @y1 = y0
          @commands << "A#{fmt(r)},#{fmt(r)},0,1,#{cw},#{fmt(cx - dx)},#{fmt(cy - dy)}" \
                       "A#{fmt(r)},#{fmt(r)},0,1,#{cw},#{fmt(x0)},#{fmt(y0)}"
        elsif da > PATH_EPSILON
          @x1 = cx + r * Math.cos(a1)
          @y1 = cy + r * Math.sin(a1)
          @commands << "A#{fmt(r)},#{fmt(r)},0,#{da >= Math::PI ? 1 : 0},#{cw},#{fmt(@x1)},#{fmt(@y1)}"
        end
      end

      def close_path
        return if @x1.nil?

        @x1 = @x0
        @y1 = @y0
        @commands << "Z"
      end

      def to_s
        @commands
      end

      private
        def fmt(value)
          rounded = value.round(4)
          rounded = 0.0 if rounded.zero?
          rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
        end
    end
end
