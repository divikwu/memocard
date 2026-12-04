// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
"use client"

import { renderSlot } from "./part-render"
import { Progress as ProgressPrimitive, ProgressIndicator as ProgressIndicatorPrimitive, ProgressLabel as ProgressLabelPrimitive, ProgressTrack as ProgressTrackPrimitive, ProgressValue as ProgressValuePrimitive } from "@ui-sdk/react/progress"
import { cnState } from "@ui/lib/utils"
import "./progress.css"

function Progress({
  className,
  children,
  value,
  ...props
}: Omit<React.ComponentProps<typeof ProgressPrimitive>, "children"> & { children?: React.ReactNode }) {
  return (
    <ProgressPrimitive
      value={value}
      data-slot="progress"
      className={cnState(className, "flex flex-wrap gap-3")}
      {...props}
    >
      {children}
      <ProgressTrack>
        <ProgressIndicator />
      </ProgressTrack>
    </ProgressPrimitive>
  )
}

function ProgressTrack({ className, ...props }: React.ComponentProps<typeof ProgressTrackPrimitive>) {
  return (
    <ProgressTrackPrimitive
      className={cnState(className, "relative flex h-3 w-full items-center overflow-x-hidden rounded-full bg-track")}
      data-slot="progress-track"
      {...props}
    />
  )
}

function ProgressIndicator({
  className,
  ...props
}: React.ComponentProps<typeof ProgressIndicatorPrimitive>) {
  return (
    <ProgressIndicatorPrimitive
      data-slot="progress-indicator"
      className={cnState(className, "ui-progress-indicator h-full bg-accent-bg transition-all")}
      {...props}
    />
  )
}

function ProgressLabel({ className, ...props }: React.ComponentProps<typeof ProgressLabelPrimitive>) {
  return (
    <ProgressLabelPrimitive
      className={cnState(className, "text-sm font-medium")}
      data-slot="progress-label"
      {...props}
    />
  )
}

function ProgressValue({ className, ...props }: React.ComponentProps<typeof ProgressValuePrimitive>) {
  return (
    <ProgressValuePrimitive
      className={cnState(className, "ml-auto text-sm text-secondary tabular-nums")}
      data-slot="progress-value"
      {...props}
      render={renderSlot("span", "progress-value", props)}
    />
  )
}

export {
  Progress,
  ProgressTrack,
  ProgressIndicator,
  ProgressLabel,
  ProgressValue,
}
