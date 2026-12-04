// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
import { renderSlot } from "./part-render"
import * as React from "react"
import { Input as InputPrimitive } from "@ui-sdk/react/input"
import { cn } from "../lib/utils"

function Input({ className, type, value, defaultValue, "data-slot": slot = "input", ...props }: React.ComponentProps<"input"> & { "data-slot"?: string }) {
  return (
    <InputPrimitive
      type={type}
      value={value === undefined ? undefined : String(value)}
      defaultValue={defaultValue === undefined ? undefined : String(defaultValue)}
      render={renderSlot("input", slot, {})}
      className={cn(
        "h-element-md w-full min-w-0 rounded-control border border-transparent bg-control px-3 py-1 text-base transition-[color,box-shadow,background-color] outline-none file:inline-flex file:h-7 file:border-0 file:bg-transparent file:text-sm file:font-medium file:text-primary placeholder:text-control-secondary disabled:pointer-events-none disabled:cursor-not-allowed disabled:opacity-50 aria-invalid:border-control-error-border aria-invalid:ring-3 aria-invalid:ring-control-error-ring md:text-sm focus-visible:focus-ring",
        className
      )}
      {...props}
    />
  )
}

export { Input }
