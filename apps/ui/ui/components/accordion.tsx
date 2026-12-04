// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
import { renderSlot } from "./part-render"
import { Accordion as AccordionPrimitive, AccordionHeader, AccordionItem as AccordionItemPrimitive, AccordionPanel, AccordionTrigger as AccordionTriggerPrimitive } from "@ui-sdk/react/accordion"
import { cn, cnState } from "@ui/lib/utils"

import { IconPlaceholder } from "@ui/showcase-icons"

function Accordion({ className, ...props }: React.ComponentProps<typeof AccordionPrimitive>) {
  return (
    <AccordionPrimitive
      data-slot="accordion"
      className={cnState(className, "flex w-full flex-col rounded-2xl border border-divider")}
      {...props}
    />
  )
}

function AccordionItem({ className, ...props }: React.ComponentProps<typeof AccordionItemPrimitive>) {
  return (
    <AccordionItemPrimitive
      data-slot="accordion-item"
      className={cnState(className, "not-last:border-b border-divider first:rounded-t-[inherit] last:rounded-b-[inherit] data-open:bg-muted/50")}
      {...props}
    />
  )
}

function AccordionTrigger({
  className,
  children,
  ...props
}: Omit<React.ComponentProps<typeof AccordionTriggerPrimitive>, "children"> & { children?: React.ReactNode }) {
  return (
    <AccordionHeader className="flex rounded-[inherit]">
      <AccordionTriggerPrimitive
        data-slot="accordion-trigger"
        tabIndex={0}
        className={cnState(
          className,
          "group/accordion-trigger relative flex flex-1 items-start justify-between gap-6 rounded-[inherit] border border-transparent p-4 text-left text-sm font-medium transition-all outline-none focus-visible:focus-ring hover:underline aria-disabled:pointer-events-none aria-disabled:opacity-50 **:data-[slot=accordion-trigger-icon]:ml-auto **:data-[slot=accordion-trigger-icon]:size-4 **:data-[slot=accordion-trigger-icon]:text-secondary"
        )}
        {...props}
      >
        {children}
        <IconPlaceholder
          lucide="ChevronDownIcon"
          tabler="IconChevronDown"
          data-slot="accordion-trigger-icon"
          hugeicons="ArrowDown01Icon"
          phosphor="CaretDownIcon"
          remixicon="RiArrowDownSLine"
          className="pointer-events-none shrink-0 group-aria-expanded/accordion-trigger:hidden"
        />
        <IconPlaceholder
          lucide="ChevronUpIcon"
          tabler="IconChevronUp"
          data-slot="accordion-trigger-icon"
          hugeicons="ArrowUp01Icon"
          phosphor="CaretUpIcon"
          remixicon="RiArrowUpSLine"
          className="pointer-events-none hidden shrink-0 group-aria-expanded/accordion-trigger:inline"
        />
      </AccordionTriggerPrimitive>
    </AccordionHeader>
  )
}

function AccordionContent({
  className,
  children,
  ...props
}: Omit<React.ComponentProps<typeof AccordionPanel>, "children"> & { children?: React.ReactNode }) {
  return (
    <AccordionPanel
      data-slot="accordion-content"
      className={cnState(
        typeof className === "function" ? className : undefined,
        "h-(--accordion-panel-height) overflow-hidden px-4 text-sm transition-[height] duration-medium-min ease-standard data-starting-style:h-0 data-ending-style:h-0"
      )}
      {...props}
      render={renderSlot("div", "accordion-content", props)}
    >
      <div
        className={cn(
          "pt-0 pb-4 [&_a]:underline [&_a]:underline-offset-3 [&_a]:hover:text-primary [&_p:not(:last-child)]:mb-4",
          typeof className === "string" ? className : undefined
        )}
      >
        {children}
      </div>
    </AccordionPanel>
  )
}

export { Accordion, AccordionItem, AccordionTrigger, AccordionContent }
