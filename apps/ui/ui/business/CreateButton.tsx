import type { ComponentProps } from "react";
import { Button } from "../components/button";
import { AddIcon } from "../icons";

type CreateButtonProps = Omit<ComponentProps<typeof Button>, "type" | "variant" | "size">;

export function CreateButton({ children, ...props }: CreateButtonProps) {
  return <Button {...props} type="button" variant="raised">
    <AddIcon aria-hidden="true" />
    {children}
  </Button>;
}
