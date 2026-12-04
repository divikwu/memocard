// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
"use client"

import { renderElement } from "@ui-sdk/react/primitive"
import { renderSlot } from "./part-render"
import * as React from "react"
import { Drawer as DrawerPrimitive, DrawerBackdrop, DrawerClose as DrawerClosePrimitive, DrawerContent as DrawerContentPrimitive, DrawerDescription as DrawerDescriptionPrimitive, DrawerTitle as DrawerTitlePrimitive, DrawerTrigger as DrawerTriggerPrimitive } from "@ui-sdk/react/drawer"
import { cn, cnState } from "../lib/utils"
import { themeScopeStyle, useThemeScopeProps } from "./theme-scope"

type SwipeDirection = "up" | "down" | "left" | "right"

const sides = { up: "top", down: "bottom", left: "left", right: "right" } as const

type DrawerContextProps = {
  hasSnapPoints: boolean
  modal: React.ComponentProps<typeof DrawerPrimitive>["modal"]
  showSwipeHandle: boolean
  swipeDirection: SwipeDirection
}

const DrawerContext = React.createContext<DrawerContextProps | null>(null)

function useDrawer() {
  const context = React.useContext(DrawerContext)

  if (!context) {
    throw new Error("useDrawer must be used within a Drawer.")
  }

  return context
}

function Drawer({
  modal = true,
  showSwipeHandle = false,
  snapPoints,
  swipeDirection = "down",
  ...props
}: React.ComponentProps<typeof DrawerPrimitive> & {
  swipeDirection?: SwipeDirection
  showSwipeHandle?: boolean
}) {
  const hasSnapPoints = snapPoints != null && snapPoints.length > 0
  const contextValue = React.useMemo(
    () => ({ hasSnapPoints, modal, showSwipeHandle, swipeDirection }),
    [hasSnapPoints, modal, showSwipeHandle, swipeDirection]
  )

  return (
    <DrawerContext.Provider value={contextValue}>
      <DrawerPrimitive
        data-slot="drawer"
        driver="pointer"
        modal={modal}
        snapPoints={snapPoints}
        side={sides[swipeDirection]}
        {...props}
      />
    </DrawerContext.Provider>
  )
}

function DrawerTrigger({ ...props }: React.ComponentProps<typeof DrawerTriggerPrimitive>) {
  return <DrawerTriggerPrimitive data-slot="drawer-trigger" {...props} render={(attributes, state) => renderElement("button", { ...attributes, "aria-expanded": state.open }, props.render, state)} />
}

function DrawerClose({ ...props }: React.ComponentProps<typeof DrawerClosePrimitive>) {
  return <DrawerClosePrimitive data-slot="drawer-close" {...props} />
}

function DrawerOverlay({
  className,
  ...props
}: React.ComponentProps<typeof DrawerBackdrop>) {
  const scope = useThemeScopeProps()
  return (
    <DrawerBackdrop
      {...scope}
      data-slot="drawer-overlay"
      className={cnState(
        className,
        scope.className, "fixed inset-0 z-50 bg-overlay select-none supports-backdrop-filter:backdrop-blur-sm"
      )}
      {...props}
      render={renderSlot("div", "drawer-overlay", props)}
    />
  )
}

function DrawerSwipeHandle({
  className,
  ...props
}: React.ComponentProps<"div">) {
  return (
    <div
      data-slot="drawer-swipe-handle"
      aria-hidden="true"
      className={cn(
        "relative z-10 flex shrink-0 cursor-grab transition-opacity duration-fast-max motion-reduce:transition-none group-data-nested-open/drawer-popup:opacity-0 group-data-nested-drawer-swiping/drawer-popup:opacity-100 group-data-[swipe-axis=x]/drawer-popup:h-full group-data-[swipe-axis=x]/drawer-popup:w-3 group-data-[swipe-axis=x]/drawer-popup:items-center group-data-[swipe-axis=y]/drawer-popup:h-3 group-data-[swipe-axis=y]/drawer-popup:w-full group-data-[swipe-axis=y]/drawer-popup:justify-center group-data-[swipe-direction=down]/drawer-popup:items-end group-data-[swipe-direction=left]/drawer-popup:order-last group-data-[swipe-direction=left]/drawer-popup:justify-start group-data-[swipe-direction=right]/drawer-popup:justify-end group-data-[swipe-direction=up]/drawer-popup:order-last group-data-[swipe-direction=up]/drawer-popup:items-start after:block after:shrink-0 after:rounded-full after:bg-muted group-data-[swipe-axis=x]/drawer-popup:after:h-[calc(var(--spacing-1)*25)] group-data-[swipe-axis=x]/drawer-popup:after:w-1.5 group-data-[swipe-axis=y]/drawer-popup:after:h-1.5 group-data-[swipe-axis=y]/drawer-popup:after:w-[calc(var(--spacing-1)*25)] active:cursor-grabbing",
        className
      )}
      {...props}
    />
  )
}

function DrawerContent({
  className,
  children,
  ...props
}: Omit<React.ComponentProps<typeof DrawerContentPrimitive>, "children"> & { children?: React.ReactNode }) {
  const scope = useThemeScopeProps()
  const { hasSnapPoints, modal, showSwipeHandle, swipeDirection } = useDrawer()
  const swipeAxis =
    swipeDirection === "down" || swipeDirection === "up" ? "y" : "x"

  return (
    <>
      {modal === true && (
        <DrawerOverlay data-snap-points={hasSnapPoints ? "" : undefined} />
      )}
        <DrawerContentPrimitive
          {...scope}
          data-swipe-direction={swipeDirection}
          data-slot="drawer-popup"
          data-swipe-axis={swipeAxis}
          data-snap-points={hasSnapPoints ? "" : undefined}
          className={cnState(
            className,
            scope.className,
            "group/drawer-popup pointer-events-auto z-50 m-2 flex min-h-0 flex-col rounded-page border bg-popover text-sm text-primary surface-floating shadow-high outline-none data-nested-open:overflow-hidden data-nested-open:brightness-95 data-[swipe-axis=x]:h-[calc(100dvh-var(--spacing-1)*4)] data-[swipe-axis=x]:w-3/4 data-[swipe-axis=x]:flex-row data-[swipe-axis=x]:sm:w-96 data-[swipe-axis=y]:max-h-[calc(100dvh-var(--spacing-1)*24)] data-[swipe-axis=y]:w-[calc(100%-var(--spacing-1)*4)] motion-reduce:transition-none"
          )}
          {...props}
          render={renderSlot("div", "drawer-popup", props)}
          style={themeScopeStyle(scope.style, props.style)}
        >
          {showSwipeHandle && <DrawerSwipeHandle />}
          <div
            data-slot="drawer-content"
            className={cn(
              "flex min-h-0 flex-1 flex-col overflow-hidden overscroll-contain rounded-[inherit] transition-opacity duration-medium ease-standard motion-reduce:transition-none select-text group-data-nested-open/drawer-popup:opacity-0 group-data-nested-drawer-swiping/drawer-popup:opacity-100 group-data-dragging/drawer-popup:select-none"
            )}
          >
            {children}
          </div>
        </DrawerContentPrimitive>
    </>
  )
}

function DrawerHeader({ className, ...props }: React.ComponentProps<"div">) {
  return (
    <div
      data-slot="drawer-header"
      className={cn(
        "flex shrink-0 flex-col gap-0.5 p-4 pb-0 group-data-[swipe-axis=y]/drawer-popup:text-center md:gap-1.5 md:text-left",
        className
      )}
      {...props}
    />
  )
}

function DrawerFooter({ className, ...props }: React.ComponentProps<"div">) {
  return (
    <div
      data-slot="drawer-footer"
      className={cn(
        "mt-auto flex shrink-0 flex-col gap-2 p-4 pt-0 pb-[max(calc(var(--spacing-1)*4),env(safe-area-inset-bottom))]",
        className
      )}
      {...props}
    />
  )
}

function DrawerTitle({ className, ...props }: React.ComponentProps<typeof DrawerTitlePrimitive>) {
  return (
    <DrawerTitlePrimitive
      data-slot="drawer-title"
      className={cnState(
        className,
        "font-heading text-xl font-medium text-primary"
      )}
      {...props}
    />
  )
}

function DrawerDescription({
  className,
  ...props
}: React.ComponentProps<typeof DrawerDescriptionPrimitive>) {
  return (
    <DrawerDescriptionPrimitive
      data-slot="drawer-description"
      className={cnState(
        className,
        "text-sm text-balance text-secondary"
      )}
      {...props}
    />
  )
}

export {
  Drawer,
  DrawerOverlay,
  DrawerSwipeHandle,
  DrawerTrigger,
  DrawerClose,
  DrawerContent,
  DrawerHeader,
  DrawerFooter,
  DrawerTitle,
  DrawerDescription,
}
