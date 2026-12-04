// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
"use client"

import { Checkbox as CheckboxPrimitive, CheckboxIndicator } from "@ui-sdk/react/checkbox"
import { cnState } from "@ui/lib/utils"

import { IconPlaceholder } from "@ui/showcase-icons"
import { HugeiconsIcon } from "@hugeicons/react"
import MinusSignIcon from "@hugeicons/core-free-icons/MinusSignIcon"

type CheckboxProps = Omit<React.ComponentProps<typeof CheckboxPrimitive>, "onCheckedChange"> & {
  indeterminate?: boolean
  onCheckedChange?: (checked: boolean) => void
}

function Checkbox({ className, checked, indeterminate, onCheckedChange, ...props }: CheckboxProps) {
  return (
    <CheckboxPrimitive
      checked={indeterminate ? "indeterminate" : checked}
      onCheckedChange={onCheckedChange && (next => onCheckedChange(next === true))}
      data-slot="checkbox"
      tabIndex={0}
      className={cnState(
        className,
        "peer relative flex size-4 shrink-0 items-center justify-center rounded-compact border border-transparent bg-track transition-shadow outline-none group-has-disabled/field:opacity-50 group-has-[:focus-visible]/field-label:outline-none! group-has-[:focus-visible]/field-label:not-data-checked:border-transparent after:absolute after:-inset-x-3 after:-inset-y-2 focus-visible:focus-ring data-disabled:cursor-not-allowed data-disabled:opacity-50 aria-invalid:border-control-error-border aria-invalid:ring-3 aria-invalid:ring-control-error-ring aria-invalid:aria-checked:border-accent-bg data-checked:border-accent-bg data-checked:bg-accent-bg data-checked:text-on-accent data-indeterminate:border-accent-bg data-indeterminate:bg-accent-bg data-indeterminate:text-on-accent group-has-[:focus-visible]/field-label:data-checked:border-accent-bg dark:data-checked:bg-accent-bg"
      )}
      {...props}
    >
      <CheckboxIndicator
        data-slot="checkbox-indicator"
        className="grid place-content-center text-current transition-none [&>svg]:size-3.5"
        render={(indicatorProps, state) => (
          <span {...indicatorProps}>
            {state.indeterminate ? (
              <HugeiconsIcon icon={MinusSignIcon} strokeWidth={2} aria-hidden="true" />
            ) : (
              <IconPlaceholder
                lucide="CheckIcon"
                tabler="IconCheck"
                hugeicons="Tick02Icon"
                phosphor="CheckIcon"
                remixicon="RiCheckLine"
              />
            )}
          </span>
        )}
      />
    </CheckboxPrimitive>
  )
}

export { Checkbox }
