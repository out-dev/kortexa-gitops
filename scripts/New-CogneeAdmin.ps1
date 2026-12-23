# Select exactly one environment for this operation.
param(
    [Parameter(Mandatory)]
    [ValidateSet('test', 'production')]
    [string]$Stage
)

# Stop if the configured cluster cannot be verified.
$ErrorActionPreference = 'Stop'
# Resolve the dedicated kubeconfig on this workstation.
$config = Join-Path $HOME ".kube/kortexa-$Stage.yaml"
# Match the selected stage to its single expected node.
$node = @{ test = 'ubuntu-16gb-nbg1-0'; production = 'ubuntu-16gb-nbg1-1' }[$Stage]
# Check the node before opening the administrator prompt.
$actual = kubectl --kubeconfig $config get nodes -o 'jsonpath={.items[*].metadata.name}'
# Refuse a missing or mismatched cluster.
if ($LASTEXITCODE -ne 0 -or $actual -ne $node) {
    # Never prompt for credentials on an unverified target.
    throw "Expected $node in $config."
}
# Show the selected target before collecting any credentials.
Write-Host "Creating a Cognee administrator on $node ($Stage)."
# Run the bundled Cognee user manager inside the API pod.
$createAdmin = @'
# Use the application's own password hashing and user creation path.
import asyncio, getpass, sys, warnings
# Never fall back to echoing input if the terminal cannot hide the password.
warnings.simplefilter('error', getpass.GetPassWarning)
# Load the pinned server's user manager and duplicate account exception.
from cognee.modules.users.methods.create_user import create_user, UserAlreadyExists
# Ask the operator for a dedicated named login.
email = input('Administrator email: ').strip()
# Keep the built-in superuser passwordless.
if not email or email.lower() == 'default_user@example.com':
    # Reject the development identity.
    sys.exit('Use a dedicated administrator email.')
# Read both entries from the private terminal.
password = getpass.getpass('New password (at least 16 characters): ')
# Refuse short or mismatched passwords before making any change.
if len(password) < 16 or password != getpass.getpass('Repeat password: '):
    # Report the input error without revealing the password.
    sys.exit('Password too short or entries did not match.')
# Create a new administrator without changing any existing account.
try:
    # Let Cognee validate the email and store the password hash.
    user = asyncio.run(create_user(email=email, password=password, is_superuser=True, is_verified=True))
# Never promote an existing regular user by email.
except UserAlreadyExists:
    # Stop on duplicate email.
    sys.exit('Account already exists. No changes were made.')
# Exclude validation input and other sensitive context from failures.
except Exception:
    # Keep errors free of password material.
    sys.exit('Could not create the administrator. Check the email and service status.')
# Verify the returned permissions.
if not (user.is_active and user.is_verified and user.is_superuser):
    # Never report success for a partial result.
    sys.exit('Check the new account before using it.')
# Confirm the result without displaying credentials.
print('Administrator created.')
'@
# Send only program text as arguments and read the credentials inside the interactive terminal.
kubectl --kubeconfig $config -n cognee exec -it deployment/cognee -c cognee -- python -c $createAdmin
# Propagate a failed remote command to the operator.
if ($LASTEXITCODE -ne 0) {
    # Avoid printing any input.
    throw 'Administrator setup did not complete.'
}
