import { useState, type ComponentProps } from "react";
import { errorMessage } from "../../src/bridge";
import { propertyDateString } from "../../src/property-dates";
import { createDatePropertyPicker } from "../../src/DatePropertyPicker.core";
import { Calendar } from "../components/calendar";
import { Button } from "../components/button";
import { Input } from "../components/input";

const PropertyCalendar = createDatePropertyPicker({ DayPicker: Calendar, Button, Input });

type CreationTimeProps = {
  createdAt: string;
  busy: boolean;
  onSave: (value: string) => Promise<void>;
  onCancel: () => void;
};

const localMinute = (date: Date) => `${propertyDateString(date)}T${String(date.getHours()).padStart(2, "0")}:${String(date.getMinutes()).padStart(2, "0")}`;

function CreationTimeForm({ createdAt, busy, onSave, onCancel }: CreationTimeProps) {
  const initial = localMinute(new Date(createdAt));
  const [draft, setDraft] = useState(initial);
  const [error, setError] = useState("");
  const selected = new Date(draft);
  const valid = /^\d{4}-/.test(draft) && Number.isFinite(selected.getTime()) && localMinute(selected) === draft;
  return <form className="grid gap-3" onSubmit={async event => {
    event.preventDefault();
    if (!valid || busy || draft === initial) return;
    setError("");
    try { await onSave(selected.toISOString()); }
    catch (cause) { setError(errorMessage(cause)); }
  }}>
    <Input aria-label="创建日期和时间" type="datetime-local" required step={60} value={draft} disabled={busy} onChange={event => { setDraft(event.target.value); setError(""); }} />
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
    <div className="flex justify-end gap-2">
      <Button type="button" variant="ghost" size="sm" disabled={busy} onClick={onCancel}>取消</Button>
      <Button type="submit" size="sm" disabled={!valid || busy || draft === initial}>保存</Button>
    </div>
  </form>;
}

export function DatePropertyPicker(props: ComponentProps<typeof PropertyCalendar> | CreationTimeProps) {
  return "createdAt" in props ? <CreationTimeForm {...props} /> : <PropertyCalendar {...props} />;
}
