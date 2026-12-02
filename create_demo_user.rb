u = User.find_or_initialize_by(email: "mountainridge@demo.skoolswap.co.za")

u.assign_attributes(
  name: "Mountain Ridge High",
  password: "Demo@2026",
  password_confirmation: "Demo@2026",
  auth_mode: "email",
  status: true,
  deleted: false,
  role: "user"
)

u.save!

puts "USER ID: #{u.id}"
puts "EMAIL: #{u.email}"
puts "AUTH MODE: #{u.auth_mode}"
puts "ROLE: #{u.role}"
puts "SHOP: #{u.shop&.name}"
puts "PROFILE: #{u.profile.present?}"
puts "WALLET: #{u.digital_wallet.present?}"
