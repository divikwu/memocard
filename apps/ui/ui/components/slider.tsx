// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
import { Slider as SliderPrimitive, SliderControl, SliderIndicator, SliderThumb, SliderTrack } from "@ui-sdk/react/slider"
import { cn, cnState } from "@ui/lib/utils"
import { useMobileActionGroup } from "./action-group"

function Slider({
  className,
  defaultValue,
  value,
  min = 0,
  max = 100,
  "aria-label": ariaLabel,
  "aria-labelledby": ariaLabelledBy,
  ...props
}: React.ComponentProps<typeof SliderPrimitive>) {
  const mobileActions = useMobileActionGroup()
  const initialValues = value ?? defaultValue
  const _values = Array.isArray(initialValues)
    ? initialValues
    : typeof initialValues === "number"
      ? [initialValues]
      : [min]

  return (
    <SliderPrimitive
      className={cnState(className, "data-horizontal:w-full data-vertical:h-full")}
      data-slot="slider"
      defaultValue={defaultValue}
      value={value}
      min={min}
      max={max}
      aria-label={ariaLabel}
      aria-labelledby={ariaLabelledBy}
      thumbAlignment="edge"
      {...props}
    >
      <SliderControl className="relative flex w-full touch-none items-center select-none data-disabled:opacity-50 data-vertical:h-full data-vertical:min-h-40 data-vertical:w-auto data-vertical:flex-col">
        <SliderTrack
          data-slot="slider-track"
          className="relative grow overflow-hidden rounded-full bg-track select-none data-horizontal:h-2 data-horizontal:w-full data-vertical:h-full data-vertical:w-2"
        >
          <SliderIndicator
            render={<div data-slot="slider-range" />}
            className="bg-accent-bg select-none data-horizontal:h-full data-vertical:w-full"
          />
        </SliderTrack>
        {Array.from({ length: _values.length }, (_, index) => (
          <SliderThumb
            data-slot="slider-thumb"
            key={index}
            index={index}
            aria-label={ariaLabel}
            aria-labelledby={ariaLabelledBy}
            className={cn("block h-4 w-6 shrink-0 rounded-full bg-on-dark shadow-control border border-border transition-[color,box-shadow,background-color] select-none not-dark:bg-clip-padding not-data-disabled:hover:ring-4 not-data-disabled:hover:ring-control-secondary/30 has-[:focus-visible]:focus-ring data-disabled:pointer-events-none data-vertical:h-6 data-vertical:w-4", mobileActions && "[@media(max-width:767px)]:border-(--color-border-floating)")}
          />
        ))}
      </SliderControl>
    </SliderPrimitive>
  )
}

export { Slider }
