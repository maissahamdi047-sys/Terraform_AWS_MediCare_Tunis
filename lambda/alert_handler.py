"""Lambda 'Alert Handler' : met en forme les evenements de securite, les envoie par SNS
et, si AUTO_CONTAIN=true, isole automatiquement une EC2 du projet (constat GuardDuty >= 7).

- GuardDuty, AWS Config, Security Hub, Inspector -> e-mail (SNS)
- Alarmes CloudWatch -> journalisees seulement (l'e-mail est deja envoye par l'alarme)
"""
import json
import os

import boto3

sns = boto3.client("sns")
ec2 = boto3.client("ec2")
TOPIC = os.environ["SNS_TOPIC_ARN"]
AUTO_CONTAIN = os.environ.get("AUTO_CONTAIN", "false").lower() == "true"
QUARANTINE_SG = os.environ.get("QUARANTINE_SG", "")
PROJECT = os.environ.get("PROJECT_TAG", "")


def _severity(value):
    try:
        v = float(value)
    except (TypeError, ValueError):
        return "INFO"
    if v >= 7:
        return "HIGH"
    if v >= 4:
        return "MEDIUM"
    return "LOW"


def _contain(instance_id):
    """Remplace les Security Groups de l'instance par le SG de quarantaine (instances du projet seulement)."""
    if not (AUTO_CONTAIN and QUARANTINE_SG and instance_id):
        return "Auto-confinement desactive ou instance inconnue."
    try:
        res = ec2.describe_instances(InstanceIds=[instance_id])
        inst = res["Reservations"][0]["Instances"][0]
        tags = {t["Key"]: t["Value"] for t in inst.get("Tags", [])}
        if tags.get("Project") != PROJECT:
            return f"{instance_id} n'appartient pas au projet : aucune action."
        old = [g["GroupId"] for g in inst["SecurityGroups"]]
        ec2.modify_instance_attribute(InstanceId=instance_id, Groups=[QUARANTINE_SG])
        ec2.create_tags(Resources=[instance_id], Tags=[
            {"Key": "IncidentStatus", "Value": "quarantined-auto"},
            {"Key": "OriginalSGs", "Value": ",".join(old)},
        ])
        return f"ISOLEE automatiquement : {instance_id} (SG d'origine : {','.join(old)}). Restaurer apres analyse."
    except Exception as exc:  # instance inexistante (constat d'exemple), droits insuffisants...
        return f"Auto-confinement impossible pour {instance_id} : {exc}"


def handler(event, context):
    print(json.dumps(event))  # trace dans CloudWatch Logs (chronologie de l'incident)
    source = event.get("source", "")
    detail = event.get("detail", {})
    region = event.get("region", "")
    account = event.get("account", "")

    if source == "aws.guardduty":
        sev = _severity(detail.get("severity"))
        res = detail.get("resource", {})
        instance_id = res.get("instanceDetails", {}).get("instanceId")
        lines = [
            f"Type      : {detail.get('type')}",
            f"Severite  : {detail.get('severity')} ({sev})",
            f"Compte    : {account}   Region : {region}",
            f"Ressource : {res.get('resourceType')} {instance_id or ''}",
            f"Description : {detail.get('description')}",
            "",
        ]
        if sev == "HIGH" and res.get("resourceType") == "Instance":
            lines.append("Action automatique : " + _contain(instance_id))
        else:
            lines.append("Action : executer scripts/incident_response.sh si l'instance est concernee.")
        subject = f"[SECURITY][{sev}] GuardDuty: {detail.get('title', 'finding')}"
    elif source == "aws.config":
        q = detail.get("newEvaluationResult", {}).get("evaluationResultIdentifier", {}).get("evaluationResultQualifier", {})
        subject = f"[SECURITY][MEDIUM] Config non conforme: {detail.get('configRuleName')}"
        lines = [
            f"Regle     : {detail.get('configRuleName')}",
            f"Ressource : {detail.get('resourceType')} / {detail.get('resourceId')}",
            f"Compte    : {account}   Region : {region}",
            f"Details   : {json.dumps(q)}",
        ]
    elif source == "aws.securityhub":
        findings = detail.get("findings", [])
        subject = f"[SECURITY][HIGH] Security Hub: {len(findings)} constat(s)"
        lines = [f"Compte : {account}   Region : {region}", ""]
        for f in findings[:5]:
            lines.append(f"- [{f.get('Severity', {}).get('Label')}] {f.get('Title')} ({f.get('ProductName')})")
    elif source == "aws.inspector2":
        subject = f"[SECURITY][{detail.get('severity', 'HIGH')}] Inspector: {detail.get('title', 'vulnerabilite')}"
        lines = [
            f"Severite  : {detail.get('severity')}",
            f"Compte    : {account}   Region : {region}",
            f"Description : {detail.get('description')}",
            "Action : appliquer le correctif (dnf update) puis relancer un scan.",
        ]
    else:
        # Alarmes CloudWatch : deja notifiees par SNS, on garde seulement la trace.
        return {"logged": True}

    sns.publish(TopicArn=TOPIC, Subject=subject[:100], Message="\n".join(lines))
    return {"published": True}
