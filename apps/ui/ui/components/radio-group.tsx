// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
"use client"

import { renderSlot } from "./part-render"
import { Radio, RadioIndicator } from "@ui-sdk/react/radio"
import { RadioGroup as RadioGroupPrimitive } from "@ui-sdk/react/radio"
import { cnState } from "@ui/lib/utils"

function RadioGroup({ className, ...props }: React.ComponentProps<typeof RadioGroupPrimitive>) {
  return (
    <RadioGroupPrimitive
      data-slot="radio-group"
      className={cnState(className, "grid w-full gap-3")}
      {...props}
    />
  )
}

function RadioGroupItem({ className, ...props }: React.ComponentProps<typeof Radio>) {
  return (
    <Radio
      data-slot="radio-group-item"
      className={cnState(
        className,
        "group/radio-group-item peer relative flex aspect-square size-4 shrink-0 rounded-full border border-transparent bg-track outline-none group-has-[:focus-visible]/field-label:border-transparent group-has-[:focus-visible]/field-label:outline-none! after:absolute after:-inset-x-3 after:-inset-y-2 focus-visible:focus-ring data-disabled:cursor-not-allowed data-disabled:opacity-50 aria-invalid:border-error aria-invalid:ring-3 aria-invalid:ring-error/20 dark:aria-invalid:border-error/50 dark:aria-invalid:ring-error/40 data-checked:bg-accent-bg data-checked:text-on-accent dark:data-checked:bg-accent-bg"
      )}
      {...props}
      render={renderSlot("button", "radio-group-item", props)}
    >
      <RadioIndicator
        render={<span data-slot="radio-group-indicator" />}
        className="flex size-4 items-center justify-center"
      >
        <span className="absolute top-1/2 left-1/2 size-2 -translate-x-1/2 -translate-y-1/2 rounded-full bg-on-accent dark:size-2.5" />
      </RadioIndicator>
    </Radio>
  )
}

export { RadioGroup, RadioGroupItem }
