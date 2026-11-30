import { useId } from "react";
import { defaults, options, type Typography } from "../../src/features/typography/preferences";
import { useTypography } from "../../src/features/typography/TypographyProvider";
import { typographyChoiceLabel, typographyLabels } from "../../src/features/typography/setting-choices";
import { Button } from "../components/button";
import { Card, CardContent } from "../components/card";
import { WebSettingSelect } from "./WebSettingSelect";

export function WebTypographySettings() {
  const id = useId();
  const { value, save, error } = useTypography();
  const field = (key: keyof Typography) => <WebSettingSelect key={key} id={`${id}-${key}`} label={typographyLabels[key]} value={value[key]} onValueChange={next => save({ ...value, [key]: next })} options={options[key].map(option => ({ value: option, label: typographyChoiceLabel(key, option, value.size) }))} />;
  return <section aria-labelledby={`${id}-section-heading`}>
    <div className="web-setting-section-heading"><h2 id={`${id}-section-heading`}>内容风格</h2><Button variant="ghost" className="text-secondary" aria-label="恢复默认风格" onClick={() => save({ ...defaults })}>恢复默认</Button></div>
    {error && <p role="status" className="text-sm text-error">{error}</p>}
    <Card className="gap-0 py-0 shadow-flat"><CardContent className="web-setting-card-content web-appearance-fields">
      {field("measure")}{field("size")}{field("leading")}{field("flow")}
    </CardContent></Card>
  </section>;
}
