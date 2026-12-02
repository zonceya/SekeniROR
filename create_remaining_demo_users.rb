demo_schools = [
  {
    name: "Riverside College",
    email: "riverside@demo.skoolswap.co.za",
    school_id: 15
  },
  {
    name: "Ironwood College",
    email: "ironwood@demo.skoolswap.co.za",
    school_id: 16
  },
  {
    name: "St. Elara's College",
    email: "stelaras@demo.skoolswap.co.za",
    school_id: 17
  },
  {
    name: "Ashridge Primary",
    email: "ashridge@demo.skoolswap.co.za",
    school_id: 18
  },
  {
    name: "Ubuntu Community School",
    email: "ubuntucommunity@demo.skoolswap.co.za",
    school_id: 21
  },
  {
    name: "Willowcrest",
    email: "willowcrest@demo.skoolswap.co.za",
    school_id: 22
  }
]

demo_schools.each do |demo|
  user = User.find_or_initialize_by(email: demo[:email])

  user.assign_attributes(
    name: demo[:name],
    password: "Demo@2026",
    password_confirmation: "Demo@2026",
    auth_mode: "email",
    status: true,
    deleted: false,
    role: "user"
  )

  user.save!

  UserSchool.find_or_create_by!(
    user_id: user.id,
    school_id: demo[:school_id]
  )

  puts "----------------------------------------"
  puts "USER ID: #{user.id}"
  puts "NAME: #{user.name}"
  puts "EMAIL: #{user.email}"
  puts "SCHOOL: #{demo[:school_id]} - #{user.current_school&.name}"
  puts "SHOP: #{user.shop&.name}"
  puts "PROFILE: #{user.profile.present?}"
  puts "WALLET: #{user.digital_wallet.present?}"
end

puts "----------------------------------------"
puts "DONE - 6 demo users created/mapped"
